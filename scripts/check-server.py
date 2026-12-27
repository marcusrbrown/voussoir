"""Pages for the checks: every path answers with a small page named after it. Prints its port."""
import html
import http.server


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name = html.escape(self.path.strip("/") or "home")
        body = f"""<!doctype html><title>Page {name}</title>
<style>:root {{ color-scheme: light dark }} body {{ font: 16px system-ui; margin: 48px }}</style>
<h1>This page is {name}</h1><p>A page to look at. <a href="/next" target="_blank">next</a></p>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
