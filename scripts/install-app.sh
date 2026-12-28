#!/bin/bash
# Puts Voussoir in /Applications, in place of the copy there, and opens it. Usage: scripts/install-app.sh [app]
# Without an app it builds a release of this checkout. VOUSSOIR_INSTALL_DIR installs elsewhere, without opening it.
set -euo pipefail
cd "$(dirname "$0")/.."

TARGET="${VOUSSOIR_INSTALL_DIR:-/Applications}/Voussoir.app"
STAGED="$TARGET.new"

stop_if_running() {
  if pgrep -f "^$TARGET/Contents/MacOS/Voussoir" > /dev/null; then
    echo "Quit Voussoir first, then run this again." >&2
    exit 1
  fi
}

stop_if_running
APP="${1:-build/Voussoir.app}"
[ $# -gt 0 ] || scripts/build-app.sh release

# Copied beside the old app and swapped in: a copy over it would keep files the new one lacks, which breaks its signature.
trap 'rm -rf "$STAGED"' EXIT
rm -rf "$STAGED"
ditto "$APP" "$STAGED"
codesign --verify --deep --strict "$STAGED"
if [ "$(defaults read "$STAGED/Contents/Info" CFBundleIdentifier)" != dev.mrbro.voussoir ] || [ ! -x "$STAGED/Contents/MacOS/Voussoir" ]; then
  echo "$APP is not Voussoir." >&2
  exit 1
fi

# A link can have opened it during the build.
stop_if_running
rm -rf "$TARGET"
mv "$STAGED" "$TARGET"
# Finder keeps showing the old icon otherwise.
touch "$TARGET"
echo "Installed build $(defaults read "$TARGET/Contents/Info" CFBundleVersion) in $TARGET"
if codesign --display --verbose "$TARGET" 2>&1 | grep '^Signature=adhoc' > /dev/null; then
  echo "It is not signed with a certificate, so it does not protect logins. Don't sign in to real accounts in it." >&2
fi
[ -n "${VOUSSOIR_INSTALL_DIR:-}" ] || open "$TARGET"
