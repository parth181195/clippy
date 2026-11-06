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
  echo "sync.sh: the Flutter host arrives with plan 5 Task 13" >&2
  exit 2
fi
