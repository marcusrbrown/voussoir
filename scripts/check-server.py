"""Pages for the checks: every path answers with a small page named after it. /sign-in sets cookies, /cookies shows
the ones it got, /file is a download, and /pushy starts
it by itself. Prints its port."""
import html
import http.server


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name = html.escape(self.path.strip("/") or "home")
        if name == "cookies":
            name = html.escape(f"cookies {self.headers.get('Cookie', 'none')}")
        body = f"""<!doctype html><title>Page {name}</title>
<style>:root {{ color-scheme: light dark }} body {{ font: 16px system-ui; margin: 48px }}</style>
<h1>This page is {name}</h1>{'<script>setTimeout(() => { location = "/file" }, 1500)</script>' if name == "pushy" else ""}<p>A page to look at. <a href="/next" target="_blank">next</a></p>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        if name == "file":
            self.send_header("Content-Disposition", "attachment; filename=check.html")
        if name == "sign-in":
            self.send_header("Set-Cookie", "login=kept; HttpOnly; SameSite=Lax; Max-Age=86400")
            self.send_header("Set-Cookie", "session=kept; HttpOnly; SameSite=Lax")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
