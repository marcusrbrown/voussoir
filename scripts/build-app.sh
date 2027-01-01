#!/bin/bash
# Builds build/Voussoir.app. Usage: scripts/build-app.sh [debug|release]
# Signs with VOUSSOIR_SIGN_IDENTITY, or this Mac's Apple Development certificate, or ad hoc without one. Only a build
# signed with a certificate keeps logins in the Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
VERSION="${VOUSSOIR_VERSION:-0.0.0-dev}"
BUILD_NUMBER="${VOUSSOIR_BUILD:-$(date -u +%Y%m%d%H%M)}"
# What Updater.swift compares with main. With changes on top it is no commit of anyone's.
COMMIT="$(git rev-parse HEAD 2>/dev/null || true)"
[ -z "$(git status --porcelain 2>/dev/null)" ] || COMMIT="$COMMIT-changed"
APP=build/Voussoir.app
FRAMEWORK="Cra Framework.framework"
IDENTITY="${VOUSSOIR_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development: / && !found { print $2; found = 1 }')}"
IDENTITY="${IDENTITY:--}"
sign() { codesign --force --timestamp=none --sign "$IDENTITY" "$@"; }

scripts/fetch-engine.sh
swift build -c "$CONFIG" --product Voussoir
BIN="$(swift build -c "$CONFIG" --product Voussoir --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Voussoir" "$APP/Contents/MacOS/Voussoir"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" -e "s/__COMMIT__/$COMMIT/" resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp resources/Voussoir.icns "$APP/Contents/Resources/Voussoir.icns"
cp resources/update.sh "$APP/Contents/Resources/update.sh"
mkdir -p "$APP/Contents/Resources/licenses"
cp LICENSE "$APP/Contents/Resources/licenses/Voussoir.txt"
cp ThirdParty/cra/LICENSE "$APP/Contents/Resources/licenses/Cra.txt"

# The signed engine copy is reused until the pin, our name on it, or the identity changes.
STAMP="build/engine-stamp"
ENGINE="$(cat vendor/engine/.stamp) $(cat scripts/name-engine.py resources/Voussoir.icns | shasum | cut -c1-12) $IDENTITY"
if [ ! -d "$APP/Contents/Frameworks/$FRAMEWORK" ] || [ "$ENGINE" != "$(cat "$STAMP" 2>/dev/null)" ]; then
  FW="$APP/Contents/Frameworks/$FRAMEWORK"
  rm -rf "$FW"
  cp -cRp "vendor/engine/$FRAMEWORK" "$FW" 2>/dev/null || ditto "vendor/engine/$FRAMEWORK" "$FW"
  scripts/name-engine.py "$FW" resources/Voussoir.icns
  # Inside out: libraries, then helpers, then the framework.
  find "$FW/Libraries/" -name '*.dylib' -print0 | while IFS= read -r -d '' library; do sign "$library"; done
  for helper in "$FW"/Versions/Current/Helpers/*; do sign "$helper"; done
  sign "$FW"
  rm -f "$APP/Contents/Resources/engine-stamp"
  echo "$ENGINE" > "$STAMP"
fi
sign "$APP"
echo "Built $APP, signed $([ "$IDENTITY" = - ] && echo "ad hoc" || echo "with a certificate")"
