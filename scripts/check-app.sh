#!/bin/bash
# Runs build/Voussoir.app (a debug build) on a throwaway profile and local pages: what the engine can do, the window's
# main flows, and moving logins between profiles. Pictures of the window go to build/check. With --network it also installs the real uBlock Origin
# and plays a protected stream. With --full-screen it takes over the screen for some seconds.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
OUT=build/check
rm -rf "$OUT" && mkdir -p "$OUT"
cp -R Tests/Fixtures/extension "$OUT/extension"
python3 scripts/check-server.py > "$WORK/port" &
SERVER=$!
APP=
cleanup() {
  local status=$?
  [ -z "$APP" ] || kill "$APP" 2>/dev/null || true
  pkill -f "$WORK/neighbor" 2>/dev/null || true
  kill "$SERVER" 2>/dev/null || true
  wait "$SERVER" 2>/dev/null || true
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
until [ -s "$WORK/port" ]; do sleep 0.1; done
ORIGIN="http://127.0.0.1:$(cat "$WORK/port")"

# check <engine|ui|peek|switcher|webkit-logins|accessibility|downloads|private|windows|windows-again|full-screen|full-screen-again|window-order|window-order-again|agents|agents-acting|login-source|logins|updates|updates-again|blocker|streaming> [data]: the app must report no failures, quit by itself and exit 0. `data` names the profile, for one that an earlier check left.
check() {
  run_check "$@" && return
  # The engine ends itself with an error when it takes over ten seconds to quit, which it does now and then on GitHub's
  # machines after everything has passed. Twice in a row is a failure.
  grep -q 'Teardown watchdog expired' "$OUT/$1.err" && grep -q '^DONE failures=0$' "$OUT/$1.out" || return 1
  echo "NOTE $1: the engine took too long to quit, so once more"
  # One that goes on from another's data needs it again.
  [ $# -gt 1 ] || rm -rf "${WORK:?}/$1"
  rm -rf "$OUT"/*downloads
  run_check "$@"
}

run_check() {
  local name="$1" data="${2:-$1}" status=0 app=build/Voussoir.app
  case "$name" in updates*) app="$WORK/installed/Voussoir.app" ;; esac
  # The windows stay behind others, where Chromium would stop drawing.
  VOUSSOIR_DATA_DIR="$WORK/$data" VOUSSOIR_CHECK="$name" VOUSSOIR_CHECK_ORIGIN="$ORIGIN" VOUSSOIR_CHECK_FOLDER="$PWD/$OUT" \
    VOUSSOIR_CHECK_SOURCE="$WORK/login-source" VOUSSOIR_CHECK_NEIGHBOR="$WORK/neighbor" \
    VOUSSOIR_CHECK_UPSTREAM="$WORK/upstream" VOUSSOIR_CHECK_COMMIT="${UPSTREAM_COMMIT:-}" \
    "$app/Contents/MacOS/Voussoir" \
    --disable-backgrounding-occluded-windows --disable-renderer-backgrounding > "$OUT/$name.out" 2> "$OUT/$name.err" &
  APP=$!
  for _ in $(seq 120); do kill -0 "$APP" 2>/dev/null || break; sleep 1; done
  if kill -0 "$APP" 2>/dev/null; then echo "FAIL $name did not quit"; kill -9 "$APP"; fi
  wait "$APP" || status=$?
  APP=
  sed -nE 's/^STORE ([0-9A-F-]{36})$/\1/p' "$OUT/$name.out" | tr 'A-F' 'a-f' | while read -r store; do
    rm -rf "$HOME/Library/WebKit/dev.mrbro.voussoir/WebsiteDataStore/$store"
  done || status=1
  cat "$OUT/$name.out"
  if [ "$status" != 0 ] || ! grep -q '^DONE failures=0$' "$OUT/$name.out"; then
    echo "$name: exit $status" >&2
    tail -30 "$OUT/$name.err" >&2
    return 1
  fi
}

check engine
check ui
check peek
check switcher
check webkit-logins
check accessibility
check downloads
check windows
check windows-again windows
check private
check agents
check agents-acting
# The first search shows that the second would find something.
grep -rqa news "$WORK/private" || { echo "FAIL found no trace of the main window's pages" >&2; exit 1; }
if grep -rla only-in-private "$WORK/private"; then
  echo "FAIL a private window left something behind" >&2
  exit 1
fi
echo "PASS private windows leave nothing behind"
check login-source
check logins
# An app that can replace itself, and a repository whose build only copies this one.
mkdir -p "$WORK/installed" "$WORK/upstream/scripts"
cat > "$WORK/copy.sh" <<END
#!/bin/bash
# copy.sh <to> <commit> <build number>
set -euo pipefail
rm -rf "\$1"
cp -cRp "$PWD/build/Voussoir.app" "\$1" 2> /dev/null || ditto "$PWD/build/Voussoir.app" "\$1"
/usr/libexec/PlistBuddy -c "Set :VoussoirCommit \$2" -c "Set :CFBundleVersion \$3" "\$1/Contents/Info.plist"
codesign --force --sign - "\$1" 2> /dev/null
END
cat > "$WORK/upstream/scripts/build-app.sh" <<END
#!/bin/bash
set -euo pipefail
[ "\$1" = release ] && [ "\$VOUSSOIR_SIGN_IDENTITY" = check ]
mkdir -p build
bash "$WORK/copy.sh" build/Voussoir.app "\$(git rev-parse HEAD)" 2
END
chmod +x "$WORK/upstream/scripts/build-app.sh"
echo build > "$WORK/upstream/.gitignore"
(
  cd "$WORK/upstream"
  export GIT_CONFIG_GLOBAL=/dev/null
  git init -q -b main && git add . && git -c user.name=Check -c user.email=check@example.com commit -qm "a version"
)
UPSTREAM_COMMIT="$(git -C "$WORK/upstream" rev-parse HEAD)"
bash "$WORK/copy.sh" "$WORK/installed/Voussoir.app" 1111111111111111111111111111111111111111 1
check updates
codesign --verify --deep --strict "$WORK/installed/Voussoir.app"
check updates-again updates

# With an import it can't finish, the app must stop before Chromium opens the profile.
mkdir -p "$WORK/broken" && touch "$WORK/broken/Waiting import"
if VOUSSOIR_DATA_DIR="$WORK/broken" VOUSSOIR_CHECK=engine VOUSSOIR_CHECK_ORIGIN="$ORIGIN" VOUSSOIR_CHECK_FOLDER="$PWD/$OUT" \
  build/Voussoir.app/Contents/MacOS/Voussoir > "$OUT/broken.out" 2> "$OUT/broken.err" || [ -e "$WORK/broken/Chromium/Local State" ]; then
  echo "FAIL started without its logins" >&2
  exit 1
fi
echo "PASS stops when it can't prepare the logins"
for option; do
  case "$option" in
    --network) check blocker; check streaming ;;
    --full-screen) swiftc -swift-version 6 -default-isolation MainActor -o "$WORK/neighbor" scripts/neighbor.swift; check full-screen; check full-screen-again full-screen; check full-screen-again full-screen; check window-order; check window-order-again window-order ;;
  esac
done
