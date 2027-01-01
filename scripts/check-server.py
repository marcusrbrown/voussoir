"""Pages for the checks: every path answers with a small page named after it. /sign-in sets cookies, with another login for /sign-in?as=other, /cookies shows
the ones it got, /file is a download, /slow is one that takes two seconds, as the page /late does, and /slower twenty. /form has things to click and fill in, and lists what it got. Prints its port."""
import html
import http.server
import json
import time

FORM = """<p id=log style="position: fixed; top: 0; right: 0; width: 40%; pointer-events: none"></p><button onclick="note('clicked')">Save it</button>
<input id=name aria-label="Your name"><textarea aria-label=Notes>old</textarea><input type=password aria-label=Password value=hunter2>
<select aria-label=Color><option>Red<option>Green</select><input type=checkbox aria-label=Agree>
<input aria-label=Locked disabled><input type=file id=picker aria-label=File><button onclick="picker.click()">Attach</button>
<div contenteditable role=textbox aria-label=Message></div><div style="height: 3000px"></div><button onclick="note('far')">Far down</button>
<script>
function note(what) { log.textContent += `[${what} ${event.type} ${event.isTrusted ? 'trusted' : 'by script'}]` }
addEventListener('change', () => note(event.target.ariaLabel + '=' + (event.target.type == 'checkbox' ? event.target.checked : event.target.value)));
addEventListener('keydown', () => { if (event.key == 'Enter') note('enter') });
</script>"""


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        # In GitHub's place, for the check of updates: /github/<newest commit>/<how main and that one compare with the app's>/...
        if self.path.startswith("/github/"):
            _, _, commit, both, *rest = self.path.split("/")
            status = both.split("-")[0 if self.path.endswith("...main") else -1]
            run = {"head_sha": commit, "head_branch": "main", "event": "push", "conclusion": "success"}
            body = json.dumps({"workflow_runs": [run]} if rest[0] == "actions" else {"status": status}).encode()
            self.send_response(404 if rest[0] == "compare" and status == "unknown" else 200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        name = html.escape(self.path.split("?")[0].strip("/") or "home")
        if name == "cookies":
            name = html.escape(f"cookies {self.headers.get('Cookie', 'none')}")
        body = f"""<!doctype html><title>Page {name}</title>
<style>:root {{ color-scheme: light dark }} body {{ font: 16px system-ui; margin: 48px }}</style>
<h1>This page is {name}</h1><p>A page to look at. <a href="/next" target="_blank">next</a></p>{FORM if name == "form" else ""}""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        if name in ("file", "slow", "slower"):
            self.send_header("Content-Disposition", f"attachment; filename={'check' if name == 'file' else name}.html")
        if name == "sign-in":
            self.send_header("Set-Cookie", f"login={self.path.partition('?as=')[2] or 'kept'}; HttpOnly; SameSite=Lax; Max-Age=86400")
            self.send_header("Set-Cookie", "session=kept; HttpOnly; SameSite=Lax")
        self.end_headers()
        if name in ("slow", "slower", "late"):
            self.wfile.write(body[:100])
            self.wfile.flush()
            time.sleep(20 if name == "slower" else 2)
            body = body[100:]
        self.wfile.write(body)

    def do_POST(self):
        self.path = f"/posted {len(self.rfile.read(int(self.headers.get('Content-Length', 0))))} bytes"
        self.do_GET()

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
