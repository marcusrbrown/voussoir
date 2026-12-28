#!/bin/bash
# Puts Voussoir in /Applications, in place of the copy there, and opens it. Usage: scripts/install-app.sh [app]
# Without an app it builds a release of this checkout.
set -euo pipefail
cd "$(dirname "$0")/.."

TARGET="${VOUSSOIR_INSTALL_DIR:-/Applications}/Voussoir.app"
if pgrep -f "^$TARGET/Contents/MacOS/Voussoir" > /dev/null; then
  echo "Quit Voussoir first, then run this again." >&2
  exit 1
fi
APP="${1:-build/Voussoir.app}"
[ $# -gt 0 ] || scripts/build-app.sh release
codesign --verify --deep --strict "$APP"

# Copied beside the old app and swapped in: a copy over it would keep files the new one lacks, which breaks its signature.
rm -rf "$TARGET.new"
ditto "$APP" "$TARGET.new"
rm -rf "$TARGET"
mv "$TARGET.new" "$TARGET"
# Finder keeps showing the old icon otherwise.
touch "$TARGET"
codesign --verify --deep --strict "$TARGET"
echo "Installed build $(defaults read "$TARGET/Contents/Info" CFBundleVersion) in $TARGET"
[ -n "${VOUSSOIR_INSTALL_DIR:-}" ] || open "$TARGET"
