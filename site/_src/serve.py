#!/usr/bin/env python3
"""Local preview that behaves like the Vercel deployment: clean URLs, compression, and the headers from vercel.json.

Usage: python3 _src/serve.py [port]      (run from site/, default port 8765)
The Vercel Web Analytics and Speed Insights scripts under /_vercel/ exist only on Vercel; here they are empty stand-ins.
"""
import gzip, http.server, io, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEXT = (".html", ".css", ".js", ".json", ".xml", ".txt", ".svg", ".md")


class Handler(http.server.SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def __init__(self, *a, **k):
        super().__init__(*a, directory=ROOT, **k)

    def log_message(self, *a):
        pass

    def end_headers(self):
        path = self.path.split("?")[0]
        config = json.load(open(os.path.join(ROOT, "vercel.json")))
        for rule in config.get("headers", []):
            if re.fullmatch(rule["source"], path):
                for h in rule["headers"]:
                    if h["key"].lower() != "content-type":
                        self.send_header(h["key"], h["value"])
        super().end_headers()

    def reply(self, status, ctype, body, extra=()):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for k, v in extra:
            self.send_header(k, v)
        self.end_headers()
        return io.BytesIO(body)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.reply(204 if self.path.startswith("/_vercel/") else 404, "text/plain", b"")

    def send_head(self):
        path = self.path.split("?")[0].split("#")[0]
        if path.startswith("/_vercel/"):
            return self.reply(200, "text/javascript", b"/* stand-in: this script exists only on Vercel */\n")
        fs = os.path.join(ROOT, path.lstrip("/"))
        if path != "/" and path.endswith("/"):
            fs = fs.rstrip("/")
        if os.path.isdir(fs):
            fs = os.path.join(fs, "index.html")
        elif not os.path.isfile(fs) and os.path.isfile(fs + ".html"):
            fs += ".html"
        status = 200
        if not os.path.isfile(fs):
            fs, status = os.path.join(ROOT, "404.html"), 404
        ctype = self.guess_type(fs)
        ctype = {".avif": "image/avif", ".webp": "image/webp", ".woff2": "font/woff2"}.get(os.path.splitext(fs)[1], ctype)
        body = open(fs, "rb").read()
        rng = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", "")) if status == 200 else None
        if rng:
            start = int(rng.group(1))
            end = min(int(rng.group(2)) if rng.group(2) else len(body) - 1, len(body) - 1)
            return self.reply(206, ctype, body[start:end + 1], [("Content-Range", "bytes %d-%d/%d" % (start, end, len(body))), ("Accept-Ranges", "bytes")])
        if fs.endswith(TEXT) and "gzip" in self.headers.get("Accept-Encoding", ""):
            return self.reply(status, ctype, gzip.compress(body, 6), [("Content-Encoding", "gzip"), ("Vary", "Accept-Encoding")])
        return self.reply(status, ctype, body, [("Accept-Ranges", "bytes")])


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
