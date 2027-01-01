#!/bin/bash
# Runs the unit tests, and those of scripts/name-engine.py. With only the Command Line Tools installed, SwiftPM needs to be told where Swift Testing is.
set -euo pipefail
cd "$(dirname "$0")/.."
ARGS=()
DEVELOPER="$(xcode-select -p)"
FRAMEWORKS="$DEVELOPER/Library/Developer/Frameworks"
if [[ "$DEVELOPER" == */CommandLineTools ]]; then
  ARGS+=(-Xswiftc -F -Xswiftc "$FRAMEWORKS" -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays
    -Xlinker -F -Xlinker "$FRAMEWORKS" -Xlinker -rpath -Xlinker "$FRAMEWORKS")
fi
# Its own build folder: other flags would rebuild the app each time.
swift test --scratch-path .build/tests ${ARGS[@]+"${ARGS[@]}"} "$@"
python3 Tests/name_engine_tests.py
