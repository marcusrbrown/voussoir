#!/bin/bash
# Runs build/Voussoir.app (a debug build) on a throwaway profile and local pages: first what the engine can do, then the
# window's main flows. Pictures of the window go to build/check.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
OUT=build/check
rm -rf "$OUT" && mkdir -p "$OUT"
python3 scripts/check-server.py > "$WORK/port" &
SERVER=$!
APP=
cleanup() {
  [ -z "$APP" ] || kill "$APP" 2>/dev/null || true
  kill "$SERVER" 2>/dev/null || true
  wait "$SERVER" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
until [ -s "$WORK/port" ]; do sleep 0.1; done
ORIGIN="http://127.0.0.1:$(cat "$WORK/port")"

# check <name> <arguments>: the app must report no failures, quit by itself and exit 0.
check() {
  local name="$1" status=0
  shift
  # The windows stay behind others, where Chromium would stop drawing.
  VOUSSOIR_DATA_DIR="$WORK/$name" build/Voussoir.app/Contents/MacOS/Voussoir "$@" \
    --disable-backgrounding-occluded-windows --disable-renderer-backgrounding > "$OUT/$name.out" 2> "$OUT/$name.err" &
  APP=$!
  for _ in $(seq 60); do kill -0 "$APP" 2>/dev/null || break; sleep 1; done
  if kill -0 "$APP" 2>/dev/null; then echo "FAIL $name did not quit"; kill -9 "$APP"; fi
  wait "$APP" || status=$?
  APP=
  cat "$OUT/$name.out"
  if [ "$status" != 0 ] || ! grep -q '^DONE failures=0$' "$OUT/$name.out"; then
    echo "$name: exit $status" >&2
    tail -30 "$OUT/$name.err" >&2
    return 1
  fi
}

check engine --engine-check "$ORIGIN"
check ui --ui-check "$ORIGIN" "$PWD/$OUT"
