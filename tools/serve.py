#!/usr/bin/env python3
"""Play Virtual World in your browser.

A Godot Web build cannot be opened from file:// — the engine fetches its .wasm
and .pck over HTTP, and browsers block that for local files. So run this:

    python3 serve.py

then open the URL it prints (http://127.0.0.1:8000 by default).

It is a plain static file server: correct MIME types for .wasm/.pck, no caching
so a rebuilt export shows up immediately, and it binds to localhost only.
"""

import argparse
import functools
import http.server
import os
import socket
import socketserver
import sys
import threading
import webbrowser

EXTRA_TYPES = {
    ".wasm": "application/wasm",
    ".pck": "application/octet-stream",
    ".js": "text/javascript",
    ".mjs": "text/javascript",
    ".json": "application/json",
    ".webmanifest": "application/manifest+json",
    ".data": "application/octet-stream",
    ".html": "text/html; charset=utf-8",
}


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {
        **http.server.SimpleHTTPRequestHandler.extensions_map,
        **EXTRA_TYPES,
    }

    def end_headers(self) -> None:
        # A rebuilt export must never be served from cache.
        self.send_header("Cache-Control", "no-store, max-age=0")
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()

    def log_message(self, fmt: str, *args) -> None:
        # Only report failures; a working load is hundreds of noisy 200s.
        if args and str(args[1]).startswith(("4", "5")):
            sys.stderr.write("  %s\n" % (fmt % args))


def free_port(preferred: int) -> int:
    for port in (preferred, preferred + 1, preferred + 2, 0):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                s.bind(("127.0.0.1", port))
                return s.getsockname()[1]
            except OSError:
                continue
    return preferred


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8000)
    parser.add_argument("--dir", default=os.path.dirname(os.path.abspath(__file__)))
    parser.add_argument("--no-open", action="store_true", help="do not launch a browser")
    args = parser.parse_args()

    root = os.path.abspath(args.dir)
    if not os.path.isfile(os.path.join(root, "index.html")):
        sys.stderr.write(
            "error: no index.html in %s\n"
            "Run this from the folder that holds the exported build.\n" % root
        )
        return 1

    port = free_port(args.port)
    handler = functools.partial(Handler, directory=root)
    socketserver.TCPServer.allow_reuse_address = True

    with socketserver.ThreadingTCPServer(("127.0.0.1", port), handler) as httpd:
        url = f"http://127.0.0.1:{port}/"
        print("Virtual World is being served from %s" % root)
        print("Open:  %s" % url)
        print("Stop:  Ctrl+C")
        if not args.no_open:
            threading.Timer(0.6, lambda: webbrowser.open(url)).start()
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nstopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
