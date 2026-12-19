#!/usr/bin/env python3
"""Serves the built website the way GitHub Pages does, for the local preview.

    python3 scripts/site-serve.py <port> <folder>

/changelog serves changelog.html, /guides/ serves guides/index.html, and an address that doesn't exist gets the
site's own 404 page, so links without .html work here as they do on the live site."""
import functools
import http.server
import pathlib
import sys

PORT, ROOT = int(sys.argv[1]), pathlib.Path(sys.argv[2]).resolve()


class Pages(http.server.SimpleHTTPRequestHandler):
    def send_head(self):
        path = self.path.split("?", 1)[0].split("#", 1)[0]
        target = ROOT / path.lstrip("/")
        if not path.endswith("/") and not target.exists() and target.with_name(target.name + ".html").is_file():
            self.path = path + ".html"
        elif not target.exists() and (ROOT / "404.html").is_file():
            body = (ROOT / "404.html").read_bytes()
            self.send_response(404)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return None
        return super().send_head()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), functools.partial(Pages, directory=str(ROOT))).serve_forever()
