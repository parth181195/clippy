#!/usr/bin/env bash
# Checks the built .deb without installing it (plan 7 Task 8): its fields,
# paths, desktop entry and an upgrade over 0.4.x's update-alternatives link
# (simulated in a scratch root), then the extracted /opt/clippy binary through
# the isolated loops (dbus.sh, capture.sh, extension.sh, and the window's class
# against the desktop entry's StartupWMClass).
#
#   tool/pkg/check-deb.sh [build/clippy_0.5.0_amd64.deb]
set -u
PKG=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$PKG/../.." && pwd)
DEB=${1:-$(ls "$ROOT"/build/clippy_*_amd64.deb | tail -1)}
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
X=$(mktemp -d -t clippy-deb-check.XXXXXX)
trap 'rm -rf "$X"' EXIT
F=$(dpkg-deb -f "$DEB" Package Version Architecture Depends)
grep -q '^Package: clippy$' <<<"$F" && grep -q '^Architecture: amd64$' <<<"$F" && grep -q 'libsodium23' <<<"$F" \
  && ok "fields: $(tr '\n' ' ' <<<"$F")" || bad "fields: $F"
LIST=$(dpkg-deb -c "$DEB")
for p in ./opt/clippy/clippy_desktop ./opt/clippy/lib/libapp.so ./opt/clippy/data/gnome-extension/metadata.json \
  ./opt/clippy/data/gnome-extension/introspect.js ./usr/share/applications/clippy.desktop \
  ./usr/share/icons/hicolor/256x256/apps/clippy.png; do
  grep -q " $p\$" <<<"$LIST" && ok "ships $p" || bad "ships $p"
done
grep -q ' ./usr/bin/clippy -> /opt/clippy/clippy_desktop$' <<<"$LIST" && ok '/usr/bin/clippy links to the bundle' || bad '/usr/bin/clippy links to the bundle'
grep -qE 'gnome-extension/(Makefile|README.md|test/)' <<<"$LIST" && bad "the extension's dev files ship" || ok "the extension's dev files don't ship"
grep -q ' ./opt/Clippy/clippy -> /opt/clippy/clippy_desktop$' <<<"$LIST" && ok "0.4.x's /opt/Clippy/clippy still starts Clippy" \
  || bad "0.4.x's /opt/Clippy/clippy still starts Clippy"
grep -q 'xdg-utils' <<<"$F" && ok 'Depends xdg-utils (links and files open with xdg-open)' || bad 'Depends xdg-utils'
dpkg-deb -e "$DEB" "$X/ctl"
[ -s "$X/ctl/md5sums" ] && ok 'md5sums' || bad 'md5sums'
grep -q ' ./usr/share/doc/clippy/copyright$' <<<"$LIST" && ok 'a copyright file' || bad 'a copyright file'

# dpkg's upgrade order over 0.4.x, which registered /usr/bin/clippy with
# update-alternatives and whose postrm re-points it at /opt/Clippy (plan 7
# final review C1), in a scratch root with this package's own postinst.
R="$X/upgrade"; mkdir -p "$R/opt/Clippy" "$R/opt/clippy" "$R/usr/bin" "$R/etc/alternatives" "$R/var/lib/dpkg/alternatives"
UA() { update-alternatives --root "$R" "$@" >/dev/null 2>&1; }
echo old >"$R/opt/Clippy/clippy"
UA --install /usr/bin/clippy clippy /opt/Clippy/clippy 100                       # 0.4.x postinst
echo new >"$R/opt/clippy/clippy_desktop"; ln -sfn /opt/clippy/clippy_desktop "$R/usr/bin/clippy"
rm -f "$R/opt/Clippy/clippy"; ln -s /opt/clippy/clippy_desktop "$R/opt/Clippy/clippy"   # 0.5.0 unpacked
UA --remove clippy /usr/bin/clippy                                                # 0.4.x postrm upgrade
DPKG_ROOT="$R" sh "$X/ctl/postinst" configure 0.4.2                              # 0.5.0 postinst
t=/usr/bin/clippy; for _ in 1 2 3 4; do [ -L "$R$t" ] || break; n=$(readlink "$R$t"); case "$n" in /*) t=$n ;; *) t=$(dirname "$t")/$n ;; esac; done
[ "$(cat "$R$t" 2>/dev/null)" = new ] && ! UA --query clippy \
  && ok "after an upgrade over 0.4.x, /usr/bin/clippy reaches 0.5 ($t) and no alternatives group is left" \
  || bad "after an upgrade over 0.4.x, /usr/bin/clippy reaches [$t]"
dpkg -x "$DEB" "$X/root"
desktop-file-validate "$X/root/usr/share/applications/clippy.desktop" && ok 'desktop entry valid' || bad 'desktop entry valid'
WANT=$(sed -n 's/^StartupWMClass=//p' "$X/root/usr/share/applications/clippy.desktop")
APPX="$X/root/opt/clippy/clippy_desktop"
for loop in dbus capture extension; do
  CLIPPY_APP="$APPX" CLIPPY_IT_TIMEOUT=300 "$ROOT/tool/it/session.sh" -- "$ROOT/tool/it/$loop.sh" 2>&1 | grep -qE "^$loop.sh: PASS" \
    && ok "the extracted binary passes $loop.sh" || bad "the extracted binary passes $loop.sh"
done
CLASS=$(CLIPPY_APP="$APPX" CLIPPY_IT_TIMEOUT=120 "$ROOT/tool/it/session.sh" -- bash -c '
  "$APP" >"$T/app.log" 2>&1 & P=$!
  for _ in $(seq 1 60); do id=$(xdotool search --name "^Clippy$" 2>/dev/null | head -1); [ -n "$id" ] && break; sleep 0.25; done
  xprop -id "$id" WM_CLASS 2>/dev/null; kill $P; wait $P 2>/dev/null' 2>/dev/null | sed -n 's/^WM_CLASS(STRING) = //p')
grep -q "\"$WANT\"" <<<"$CLASS" && ok "WM_CLASS $CLASS has StartupWMClass $WANT" || bad "WM_CLASS [$CLASS] lacks StartupWMClass $WANT"
echo "check-deb.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit $fail
