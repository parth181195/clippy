#!/usr/bin/env bash
# Puts the Linux release together in target/bundle: the binary (stripped), and data/ beside it with
# the GNOME extension's shipped files and the copy sound. Build first:
#   CLIPPY_RELEASE=stable cargo build --release --locked && tool/bundle.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/target/bundle"
rm -rf "$OUT.next" && mkdir -p "$OUT.next/data"
install -m 755 "$ROOT/target/release/clippy" "$OUT.next/clippy"
strip "$OUT.next/clippy"
(cd "$ROOT/../extension" && find . -type f -not -path './.git/*' -not -path './test/*' -not -name Makefile -not -name README.md -not -name clippy.zip) \
  | while read -r f; do install -D -m 644 "$ROOT/../extension/$f" "$OUT.next/data/gnome-extension/$f"; done
install -m 644 "$ROOT/../desktop/assets/sounds/copy.ogg" "$OUT.next/data/copy.ogg"
rm -rf "$OUT" && mv "$OUT.next" "$OUT"
du -sh "$OUT" | cut -f1
