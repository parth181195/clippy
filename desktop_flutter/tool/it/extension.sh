#!/usr/bin/env bash
# Run inside tool/it/session.sh: the app keeps the GNOME extension installed
# and enabled (P13-10, PN-08; plan 7 Task 6), against a fake gnome-shell.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
owned() { gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
  --method org.freedesktop.DBus.NameHasOwner "$1" 2>/dev/null | grep -q true; }
DEST="$XDG_DATA_HOME/gnome-shell/extensions/clippy@io.clippy"
gjs -m "$IT/fake-gnome-shell.js" >"$T/shell.log" 2>&1 &
for _ in $(seq 1 40); do owned org.gnome.Shell && break; sleep 0.25; done
run() { # one launch on GNOME, until the extension's done
  XDG_CURRENT_DESKTOP=ubuntu:GNOME "$APP" --hidden >"$T/app.log" 2>&1 &
  local pid=$!
  for _ in $(seq 1 60); do grep -q '\[clippy\] ready' "$T/app.log" && break; sleep 0.25; done
  sleep 3
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
}
run
[ -f "$DEST/metadata.json" ] && [ -f "$DEST/introspect.js" ] && [ ! -e "$DEST/Makefile" ] \
  && ok 'the first launch installs the shipped files' || bad 'the first launch installs the shipped files'
grep -q 'EnableExtension clippy@io.clippy' "$T/shell.log" && grep -q '\[gnome-ext\] enabled' "$T/app.log" \
  && ok 'and enables it live' || bad 'and enables it live'
grep -q '"version-name": "0.5.0"' "$DEST/metadata.json" && ok 'version-name 0.5.0' || bad 'version-name 0.5.0'
BEFORE=$(stat -c %Y.%s "$DEST/extension.js")
sleep 1.1
run
[ "$(stat -c %Y.%s "$DEST/extension.js")" = "$BEFORE" ] && ! grep -q '\[gnome-ext\] \(installed\|updated\)' "$T/app.log" \
  && ok 'a second launch writes nothing' || bad 'a second launch writes nothing'
echo '// v0.4.2' >"$DEST/extension.js"
run
grep -q '\[gnome-ext\] updated' "$T/app.log" && ! grep -q 'v0.4.2' "$DEST/extension.js" \
  && ok 'an older copy is updated (and a re-login is asked for)' || bad 'an older copy is updated'
XDG_CURRENT_DESKTOP=KDE "$APP" --hidden >"$T/kde.log" 2>&1 & P=$!
rm -rf "$DEST"; sleep 4; kill $P 2>/dev/null; wait $P 2>/dev/null
[ ! -e "$DEST" ] && ok 'off GNOME, nothing is installed' || bad 'off GNOME, nothing is installed'
echo "extension.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
[ "$fail" = 0 ] || { tail -5 "$T/app.log"; cat "$T/shell.log"; }
exit $fail
