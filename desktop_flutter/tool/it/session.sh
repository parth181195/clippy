#!/usr/bin/env bash
# Run a command inside an isolated, headless GNOME (mutter) session.
#
#   tool/it/session.sh [--mesa] [--dconf] [--net] [--monitors WxH[,WxH]] -- <command…>
#
# --net runs the whole session in tool/it/netns.sh: a private network (only
# lo) and a private system bus, for anything that binds 43117 or calls Avahi.
#
# Isolation (spec §8): its own HOME, XDG_CONFIG/DATA/CACHE_HOME, XDG_RUNTIME_DIR
# (mode 700) and session bus; GSETTINGS_BACKEND=memory unless --dconf. Never
# touches the owner's desktop, Clippy or dconf.
#
# The command sees: T (temp root), APP (release bundle binary, or $CLIPPY_APP), CLIPPY_DB
# (where the app's database lands), CLIPPY_ISOLATED=1 (test-only flags refuse
# to run without it), IT (this directory, with the clip_offer helper).
#
# Headless limits: `xdotool key` (XTEST) doesn't reach windows; xclip offers a
# single target, and its large (INCR) transfers fail when read right after it
# takes the clipboard: use `$IT/clip_offer` (see clip_offer.c) for both.
# clip_offer is a Wayland client unless GDK_BACKEND=x11; the loops force x11,
# because a Wayland clip_offer's copy never reached Clippy's owner-change
# events here (plan 1, Task 4; why mutter doesn't pass it on is unverified).
# Daemons the command starts (xclip, clip_offer) must not hold its stdout.
set -u
IT=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$IT/../.." && pwd)
MESA=; DCONF=; NET=; MONITORS=2560x1440
while [ $# -gt 0 ]; do
  case "$1" in
    --mesa) MESA=1; shift ;;
    --dconf) DCONF=1; shift ;;
    --net) NET=1; shift ;;
    --monitors) MONITORS=$2; shift 2 ;;
    --) shift; break ;;
    *) echo "usage: session.sh [--mesa] [--dconf] [--net] [--monitors WxH[,WxH]] -- <command…>" >&2; exit 2 ;;
  esac
done
[ $# -gt 0 ] || { echo "session.sh: no command" >&2; exit 2; }

if [ ! -x "$IT/clip_offer" ]; then
  cc -o "$IT/clip_offer" "$IT/clip_offer.c" $(pkg-config --cflags --libs gtk+-3.0) -Wno-deprecated-declarations || exit 2
fi
if [ ! -x "$IT/stall_owner" ] || [ "$IT/stall_owner.c" -nt "$IT/stall_owner" ]; then
  cc -o "$IT/stall_owner" "$IT/stall_owner.c" $(pkg-config --cflags --libs x11) || exit 2
fi

T=$(mktemp -d -t clippy-it.XXXXXX)
mkdir -p "$T/run" "$T/home" "$T/cfg/xdg-desktop-portal" "$T/data" "$T/cache"
chmod 700 "$T/run"
# Headless, the GNOME portal has no FileChooser; the GTK one does.
printf '[preferred]\ndefault=gtk\n' > "$T/cfg/xdg-desktop-portal/portals.conf"

cleanup() {
  sleep 2
  for m in "$T/run/doc" "$T/run/gvfs"; do mountpoint -q "$m" && fusermount3 -u "$m"; done
  rm -rf "$T"
}
trap cleanup EXIT

VMON=()
IFS=, read -ra LIST <<< "$MONITORS"
for m in "${LIST[@]}"; do VMON+=(--virtual-monitor "$m"); done

ENVV=(PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/cfg" XDG_DATA_HOME="$T/data"
      XDG_CACHE_HOME="$T/cache" XDG_RUNTIME_DIR="$T/run" LANG=C.UTF-8 GIO_USE_VFS=local
      T="$T" IT="$IT" APP="${CLIPPY_APP:-$ROOT/build/linux/x64/release/bundle/clippy_desktop}"
      CLIPPY_DB="$T/cfg/clippy/clippy/clippy.db" CLIPPY_ISOLATED=1 CLIPPY_MESA="$MESA")
[ -n "$DCONF" ] || ENVV+=(GSETTINGS_BACKEND=memory)
# The memory self-test's knobs (tool/mem/run.sh).
for v in CLIPPY_MEM_ROUNDS CLIPPY_MEM_REST CLIPPY_MEM_LEAK_MB CLIPPY_MEM_HIDE CLIPPY_MEM_NO_TRANSFER CLIPPY_MEM_SHOTS CLIPPY_MEM_SHOTS_MODE GLIBC_TUNABLES; do [ -n "${!v:-}" ] && ENVV+=("$v=${!v}"); done

# Mesa (software GL) applies to the command and its children, not to mutter.
LAUNCH=(timeout "${CLIPPY_IT_TIMEOUT:-1200}" env -i "${ENVV[@]}")
INNER=(dbus-run-session -- mutter --headless --wayland "${VMON[@]}" --
  bash -c 'if [ -n "$CLIPPY_MESA" ]; then export __GLX_VENDOR_LIBRARY_NAME=mesa LIBGL_ALWAYS_SOFTWARE=1 __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json; fi; exec "$@"' _ "$@")
if [ -n "$NET" ]; then
  # env -i drops the private system bus's address: hand it on explicitly.
  "$IT/netns.sh" -- bash -c 'n=$1; shift; launch=("${@:1:n}"); shift "$n"
    exec "${launch[@]}" DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SYSTEM_BUS_ADDRESS" CLIPPY_NETNS=1 "$@"' \
    _ "${#LAUNCH[@]}" "${LAUNCH[@]}" "${INNER[@]}" &
else
  "${LAUNCH[@]}" "${INNER[@]}" &
fi
SESSION=$!
wait "$SESSION"
exit $?
