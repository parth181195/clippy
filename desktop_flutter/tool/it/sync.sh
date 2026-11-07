#!/usr/bin/env bash
# The sync wire against a desktop, with tool/it/fake_phone.dart as the phone:
#
#   tool/it/sync.sh --electron [--quick]   v0.4.2's own sync code (the baseline)
#   tool/it/sync.sh [--quick]              the Flutter build (plan 5, Task 13)
#
# Everything runs in tool/it/netns.sh's private network: nothing reaches the
# LAN, the owner's phone, or a live Clippy on 43117. --electron runs v0.4.2's
# compiled sync code with the Electron binary as plain Node
# (ELECTRON_RUN_AS_NODE=1): no window, no clipboard, a temp HOME.
set -u
IT=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$IT/../.." && pwd)
HOST=flutter; QUICK=
for x in "$@"; do case "$x" in --electron) HOST=electron ;; --quick) QUICK=--quick ;; esac; done
T=$(mktemp -d -t clippy-sync.XXXXXX)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/probe" "$T/home"
dart compile exe "$IT/fake_phone.dart" -o "$T/fake_phone" >/dev/null || exit 2
if [ "$HOST" = electron ]; then
  git -C "$ROOT/.." diff --quiet v0.4.2 -- desktop/electron || { echo "desktop/electron differs from v0.4.2" >&2; exit 2; }
  E="$ROOT/../desktop/node_modules/electron/dist/electron"
  "$IT/netns.sh" -- bash -c '
    HOME="$1/home" ELECTRON_RUN_AS_NODE=1 "$2" "$3/electron_host.cjs" "$1/probe" "$1/c.db" >"$1/host.log" 2>&1 &
    HOSTPID=$!
    for _ in $(seq 1 50); do grep -q "\[sync\] ready" "$1/host.log" 2>/dev/null && break; sleep 0.1; done
    python3 -I "$3/sync_driver.py" --host electron --dir "$1/probe" --db "$1/c.db" --phone "$1/fake_phone" --log "$1/host.log" $4
    rc=$?
    kill "$HOSTPID" 2>/dev/null; wait "$HOSTPID" 2>/dev/null
    [ $rc = 0 ] || { echo "--- host log (tail)"; grep -v "^\s*$" "$1/host.log" | tail -${SYNC_LOG_LINES:-25}; }
    exit $rc' _ "$T" "$E" "$IT" "$QUICK"
else
  # The release build in a headless session inside the private network: a
  # fake Avahi on its system bus, the fake shell, and xclip for captures.
  CLIPPY_IT_TIMEOUT=${CLIPPY_IT_TIMEOUT:-900} "$IT/session.sh" --net -- bash -c '
    PHONE=$1; QUICK=$2
    mkdir -p "$T/probe"
    gjs -m "$IT/fake-avahi.js" >"$T/avahi.log" 2>&1 &
    AVAHI=$!
    echo "0 0 2560 1440" >"$T/answer"
    gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
    FAKE=$!
    printf "#!/bin/sh\nprintf %%s \"\$1\" | xclip -selection clipboard >/dev/null 2>&1\nsleep 1.2\n" >"$T/copy.sh"
    chmod +x "$T/copy.sh"
    "$APP" --hidden --sync-probe "$T/probe" --sync-host 127.0.0.1 >"$T/app.log" 2>&1 &
    APPPID=$!
    for _ in $(seq 1 120); do grep -q "\[sync\] probe ready" "$T/app.log" 2>/dev/null && break; sleep 0.25; done
    python3 -I "$IT/sync_driver.py" --host flutter --dir "$T/probe" --db "$CLIPPY_DB" --phone "$PHONE" --log "$T/app.log" \
      --capture "$T/copy.sh" --avahi-log "$T/avahi.log" $QUICK
    rc=$?
    [ $rc = 0 ] || { echo "--- app log (tail)"; grep -v "^\s*$" "$T/app.log" | tail -${SYNC_LOG_LINES:-25}; }
    kill "$APPPID" "$FAKE" "$AVAHI" 2>/dev/null
    wait "$APPPID" "$FAKE" "$AVAHI" 2>/dev/null
    exit $rc' _ "$T/fake_phone" "$QUICK"
fi
