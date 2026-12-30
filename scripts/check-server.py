"""Pages for the checks: every path answers with a small page named after it. /sign-in sets cookies, /cookies shows
the ones it got, /file is a download, /slow is one that takes two seconds, as the page /late does. Prints its port."""
import html
import http.server
import time


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name = html.escape(self.path.split("?")[0].strip("/") or "home")
        if name == "cookies":
            name = html.escape(f"cookies {self.headers.get('Cookie', 'none')}")
        body = f"""<!doctype html><title>Page {name}</title>
<style>:root {{ color-scheme: light dark }} body {{ font: 16px system-ui; margin: 48px }}</style>
<h1>This page is {name}</h1><p>A page to look at. <a href="/next" target="_blank">next</a></p>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        if name in ("file", "slow"):
            self.send_header("Content-Disposition", f"attachment; filename={'check' if name == 'file' else name}.html")
        if name == "sign-in":
            self.send_header("Set-Cookie", "login=kept; HttpOnly; SameSite=Lax; Max-Age=86400")
            self.send_header("Set-Cookie", "session=kept; HttpOnly; SameSite=Lax")
        self.end_headers()
        if name in ("slow", "late"):
            self.wfile.write(body[:100])
            self.wfile.flush()
            time.sleep(2)
            body = body[100:]
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
