"""Regression for api_pool.gd. Only a loopback peer is used. Usage: python3 qa_wire_body.py godot /path/to/mobile.pck."""
from collections import Counter
import gzip
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time

hits = Counter()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_POST(self):
        path = self.path.removeprefix("/")
        hits[path] += 1
        assert self.rfile.read(int(self.headers["Content-Length"])) == b"{}"
        assert "x-drenovar-session" not in self.headers
        body = b'{"ok":true}'
        self.send_response({"empty": 204, "cached": 304}.get(path, 200))
        if path == "chunked":
            self.send_header("Transfer-Encoding", "chunked")
            body = b'6\r\n{"ok":\r\n5\r\ntrue}\r\n0\r\n\r\n'
        else:
            if path.endswith("gzip"):
                self.send_header("Content-Encoding", "gzip")
                body = gzip.compress(body)
            if path == "empty":
                body = b""
            self.send_header("Content-Length", str(len(body) + (11 if path == "short" else 0)))
            if path == "cached":
                body = b""
            if path == "partial_gzip":
                body = body[:1]
        self.end_headers()
        self.wfile.write(body)
        self.wfile.flush()
        if path in {"short", "partial_gzip"}:
            time.sleep(0.04)
            self.close_connection = True


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as home:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        script = Path(__file__).with_suffix(".gd").resolve()
        cmd = [sys.argv[1], "--headless", "--main-pack", sys.argv[2], "-s", str(script),
               "--", str(server.server_port)]
        clean = dict(PATH=os.environ["PATH"], HOME=home, XDG_DATA_HOME=home, LANG="C.UTF-8")
        proc = subprocess.run(cmd, env=clean, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              timeout=60, text=True)
        print(proc.stdout)
        server.shutdown()
    expected = "fixed short chunked gzip partial_gzip empty cached fixed_again".split()
    if proc.returncode or hits != Counter(expected) or "ERROR:" in proc.stdout or "WIRE failures=[]" not in proc.stdout:
        print("FAIL", hits)
        sys.exit(1)
    print("PASS 8 replies, one POST per case")
