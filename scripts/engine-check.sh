#!/bin/bash
# Runs build/Voussoir.app against a local page on a throwaway profile and reports what the engine can do.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
cat > "$WORK/server.py" <<'PY'
import http.server, sys
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b'<!doctype html><title>engine check</title><h1>engine check</h1><a href="/next" target="_blank">next</a>'
        self.send_response(200); self.send_header('Content-Type', 'text/html'); self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args): pass
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
PY
python3 "$WORK/server.py" > "$WORK/port" &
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

VOUSSOIR_DATA_DIR="$WORK/data" build/Voussoir.app/Contents/MacOS/Voussoir --engine-check "http://127.0.0.1:$(cat "$WORK/port")" \
  > "$WORK/out" 2> "$WORK/err" &
APP=$!
for _ in $(seq "${TIMEOUT:-60}"); do kill -0 "$APP" 2>/dev/null || break; sleep 1; done
if kill -0 "$APP" 2>/dev/null; then echo "FAIL timed out"; kill -9 "$APP"; cat "$WORK/out"; tail -30 "$WORK/err"; exit 1; fi
STATUS=0; wait "$APP" || STATUS=$?
cat "$WORK/out"
echo "exit $STATUS"
if [ "$STATUS" != 0 ] || ! grep -q '^DONE failures=0$' "$WORK/out"; then tail -30 "$WORK/err"; exit 1; fi
