#!/bin/bash
# Downloads the pinned engine into vendor/engine and checks its SHA-256. Does nothing when it is already there.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/engine.env

[ "$(uname -m)" = arm64 ] || { echo "Voussoir builds on Apple silicon only" >&2; exit 1; }

DIR=vendor/engine
STAMP="$ENGINE_TAG $ENGINE_SHA256_ARM64"
if [ -d "$DIR/Cra Framework.framework" ] && [ "$(cat "$DIR/.stamp" 2>/dev/null)" = "$STAMP" ]; then
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "Downloading $ENGINE_TAG"
curl -fL --retry 3 --progress-bar -o "$TMP/engine.tar.xz" \
  "https://github.com/$ENGINE_REPO/releases/download/$ENGINE_TAG/cra_framework_arm64.tar.xz"
echo "$ENGINE_SHA256_ARM64  $TMP/engine.tar.xz" | shasum -a 256 -c - >/dev/null ||
  { echo "Checksum mismatch for $ENGINE_TAG" >&2; exit 1; }

rm -rf "$DIR"
mkdir -p "$DIR"
tar -xJf "$TMP/engine.tar.xz" -C "$DIR"
[ -d "$DIR/Cra Framework.framework" ] || { echo "No engine framework in the archive" >&2; exit 1; }
echo "$STAMP" > "$DIR/.stamp"
