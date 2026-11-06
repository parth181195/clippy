#!/usr/bin/env bash
# Run a command in a private network namespace with a private system bus:
#
#   tool/it/netns.sh -- <command…>
#
# The namespace has only `lo` (bwrap brings it up), so nothing bound inside,
# 43117 included, is reachable from the LAN or seen by the owner's phone, and
# nothing inside reaches the LAN. The real system bus socket stays visible on
# disk, so DBUS_SYSTEM_BUS_ADDRESS points at a private bus in $NS: Avahi calls
# go to tool/it/fake-avahi.js, never the owner's avahi-daemon. The filesystem
# is the host's (bwrap --dev-bind / /); $T and every other path keep working.
set -u
[ "${1:-}" = -- ] && shift
[ $# -gt 0 ] || { echo "usage: netns.sh -- <command…>" >&2; exit 2; }
command -v bwrap >/dev/null || { echo "netns.sh: bwrap is missing" >&2; exit 2; }
NS=$(mktemp -d -t clippy-netns.XXXXXX)
trap 'rm -rf "$NS"' EXIT
cat >"$NS/system.conf" <<CONF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>system</type>
  <listen>unix:path=$NS/system_bus_socket</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
CONF
exec bwrap --dev-bind / / --unshare-net --die-with-parent -- bash -c '
  dbus-daemon --config-file="$1/system.conf" --nofork --nopidfile >/dev/null 2>&1 &
  BUS=$!
  for _ in $(seq 1 40); do [ -S "$1/system_bus_socket" ] && break; sleep 0.05; done
  export DBUS_SYSTEM_BUS_ADDRESS="unix:path=$1/system_bus_socket" CLIPPY_NETNS=1
  shift
  "$@"; rc=$?
  kill "$BUS" 2>/dev/null
  exit $rc' _ "$NS" "$@"
