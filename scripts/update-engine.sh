#!/bin/bash
# Moves the engine pin: scripts/engine.env and the vendored header, together. Usage: scripts/update-engine.sh [engine-tag]
# Without a tag it takes the newest engine release. Needs gh, signed in.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/engine.env

HEADER=Sources/CraEngine/include/CraEngine.h
ASSET=cra_framework_arm64.tar.xz

die() { echo "$*" >&2; exit 1; }
# A file of the upstream repository at a commit, byte for byte.
upstream() { gh api -H "Accept: application/vnd.github.raw" "repos/$ENGINE_REPO/contents/$1?ref=$2"; }

TAG="${1:-}"
if [ -z "$TAG" ]; then
  TAG="$(gh release list --repo "$ENGINE_REPO" --limit 100 --exclude-drafts --json tagName,publishedAt \
    --jq '[.[] | select(.tagName | startswith("engine-"))] | sort_by(.publishedAt) | last | .tagName // empty')"
  [ -n "$TAG" ] || die "No engine release in $ENGINE_REPO"
fi
[[ "$TAG" =~ ^engine-([0-9.]+)-([0-9]+)$ ]] || die "Not an engine tag: $TAG"
CHROMIUM="${BASH_REMATCH[1]}"
BUILD="${BASH_REMATCH[2]}"

DIGEST="$(gh api "repos/$ENGINE_REPO/releases/tags/$TAG" --jq ".assets[] | select(.name == \"$ASSET\") | .digest")"
[[ "$DIGEST" =~ ^sha256:([0-9a-f]{64})$ ]] || die "$TAG has no SHA-256 digest for $ASSET"
SHA256="${BASH_REMATCH[1]}"

# An engine tag is not the source of its build: it marks main as it was at publishing, before the change that goes with
# the engine merged. The header comes from the commit on main that moved upstream's own pin to this release.
COMMITS="$(gh api "repos/$ENGINE_REPO/commits?path=scripts/fetch-engine.sh&per_page=100" --jq '.[].sha')"
COMMIT=
for sha in $COMMITS; do # newest first
  pin="$(upstream scripts/fetch-engine.sh "$sha")"
  if [[ "$pin" == *"ENGINE_VERSION:-$CHROMIUM}"* && "$pin" == *"engine-\${ENGINE_VERSION}-$BUILD}"* ]]; then
    COMMIT="$sha"
  elif [ -n "$COMMIT" ]; then
    break
  fi
done
[ -n "$COMMIT" ] || die "No commit on $ENGINE_REPO's main pins $TAG in scripts/fetch-engine.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
upstream "$HEADER" "$COMMIT" > "$TMP/header"
sed -e "s|^ENGINE_TAG=.*|ENGINE_TAG=$TAG|" \
  -e "s|^ENGINE_SHA256_ARM64=.*|ENGINE_SHA256_ARM64=$SHA256|" \
  -e "s|^ENGINE_HEADER_COMMIT=.*|ENGINE_HEADER_COMMIT=$COMMIT|" \
  scripts/engine.env > "$TMP/engine.env"
cp "$TMP/header" "$HEADER"
cp "$TMP/engine.env" scripts/engine.env

echo "Pinned $TAG, header from ${COMMIT:0:12}"
echo "Check it: scripts/test.sh && scripts/build-app.sh && scripts/engine-check.sh"
