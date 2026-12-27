#!/bin/bash
# Builds build/Voussoir.app, signed ad hoc. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
VERSION="${VOUSSOIR_VERSION:-0.0.0-dev}"
BUILD_NUMBER="${VOUSSOIR_BUILD:-$(date +%Y%m%d%H%M)}"
APP=build/Voussoir.app
FRAMEWORK="Cra Framework.framework"

scripts/fetch-engine.sh
swift build -c "$CONFIG" --product Voussoir
BIN="$(swift build -c "$CONFIG" --product Voussoir --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Voussoir" "$APP/Contents/MacOS/Voussoir"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
mkdir -p "$APP/Contents/Resources/licenses"
cp LICENSE "$APP/Contents/Resources/licenses/Voussoir.txt"
cp ThirdParty/cra/LICENSE "$APP/Contents/Resources/licenses/Cra.txt"

# The signed engine copy is reused until the pin changes.
STAMP="$APP/Contents/Resources/engine-stamp"
if ! cmp -s vendor/engine/.stamp "$STAMP" 2>/dev/null; then
  FW="$APP/Contents/Frameworks/$FRAMEWORK"
  rm -rf "$FW"
  cp -cRp "vendor/engine/$FRAMEWORK" "$FW" 2>/dev/null || ditto "vendor/engine/$FRAMEWORK" "$FW"
  # Inside out: libraries, then helpers, then the framework.
  find "$FW/Libraries/" -name '*.dylib' -print0 | xargs -0 -n 1 codesign --force --sign -
  for helper in "$FW"/Versions/Current/Helpers/*; do codesign --force --sign - "$helper"; done
  codesign --force --sign - "$FW"
  cp vendor/engine/.stamp "$STAMP"
fi
codesign --force --sign - "$APP"
echo "Built $APP"
