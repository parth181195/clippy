#!/usr/bin/env bash
# Build the clippy 0.5.0 .deb (plan 7 Task 8, Call 7): the release bundle
# with its build facts under /opt/clippy, /usr/bin/clippy, the desktop entry
# whose id v0.4.2's toggle shortcut and extension launch (PX-03), and the
# hicolor icons. Same package name as 0.4.x, so apt replaces it (§9).
#
#   tool/pkg/build-deb.sh [--no-build]     → build/clippy_<version>_amd64.deb
#
# Never installs anything: installing is the owner's (sudo).
set -euo pipefail
PKG=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$PKG/../.." && pwd)
REPO=$(cd "$ROOT/.." && pwd)
VERSION=$(sed -nE "s/^const appVersion = '([^']+)';/\1/p" "$ROOT/lib/app/version.dart")
[ -n "$VERSION" ] || { echo "no appVersion" >&2; exit 2; }
if [ "${1:-}" != --no-build ]; then
  # The commit for About (Flutter's own version reaches it by itself).
  COMMIT=$(git -C "$REPO" rev-parse --short HEAD)
  (cd "$ROOT" && flutter build linux --release --dart-define=CLIPPY_COMMIT="$COMMIT") >/dev/null
fi
BUNDLE="$ROOT/build/linux/x64/release/bundle"
[ -f "$BUNDLE/data/gnome-extension/metadata.json" ] || { echo "the bundle has no gnome-extension" >&2; exit 2; }
STAGE=$(mktemp -d -t clippy-deb.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/DEBIAN" "$STAGE/opt" "$STAGE/usr/bin" "$STAGE/usr/share/applications"
cp -a "$BUNDLE" "$STAGE/opt/clippy"
ln -s /opt/clippy/clippy_desktop "$STAGE/usr/bin/clippy"
install -m 0644 "$PKG/clippy.desktop" "$STAGE/usr/share/applications/clippy.desktop"
for s in 128 256 512; do
  install -D -m 0644 "$REPO/desktop/assets/icons/${s}x${s}.png" "$STAGE/usr/share/icons/hicolor/${s}x${s}/apps/clippy.png"
done
SIZE=$(du -sk --exclude=DEBIAN "$STAGE" | cut -f1)
cat >"$STAGE/DEBIAN/control" <<CONTROL
Package: clippy
Version: $VERSION
Architecture: amd64
Maintainer: Parth <parthjansari@outlook.com>
Installed-Size: $SIZE
Depends: libgtk-3-0, libsodium23, libssl3
Recommends: avahi-daemon, gnome-keyring, xdg-desktop-portal-gnome
Section: utils
Priority: optional
Homepage: https://github.com/parth181195/clippy
Description: Clipboard manager for GNOME, with phone sync
 Clipboard history in a panel on the pointer's monitor, two-factor codes,
 a screenshot editor, and encrypted sync with the Clippy phone app over
 your local network.
CONTROL
find "$STAGE" -type d -exec chmod 0755 {} +
OUT="$ROOT/build/clippy_${VERSION}_amd64.deb"
dpkg-deb --root-owner-group --build "$STAGE" "$OUT" >/dev/null
echo "$OUT"
