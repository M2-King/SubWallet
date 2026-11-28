#!/usr/bin/env python3
"""SubWallet sync server.

A tiny, dependency-free blob store for SubWallet's cross-device sync.
The app encrypts everything on the device before uploading, so this server
only ever stores ciphertext; it never sees your subscriptions.

API (all requests need `Authorization: Bearer <token>`):
  GET  /v1/health              -> 200 "ok"
  GET  /v1/blob/<vault>        -> 200 body + ETag, or 404
  PUT  /v1/blob/<vault>        -> 200/201 + ETag
       If-Match: "<etag>"      -> only overwrite that version (else 412)
       If-None-Match: *        -> only create (else 412)

Run:
  SUBWALLET_TOKEN=change-me python3 subwallet_sync_server.py --port 8787 --data ./data
"""

import argparse
import hashlib
import hmac
import os
import re
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BYTES = 5 * 1024 * 1024
VAULT_RE = re.compile(r"^[a-f0-9]{16,64}$")
LOCK = threading.Lock()


def etag_of(data: bytes) -> str:
    return '"' + hashlib.sha256(data).hexdigest()[:32] + '"'


class Handler(BaseHTTPRequestHandler):
    server_version = "SubWalletSync/1.0"
    token = ""
    data_dir = "."

    # ---- helpers -------------------------------------------------------
    def _send(self, code, body=b"", etag=None, ctype="application/octet-stream"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if etag:
            self.send_header("ETag", etag)
        self.end_headers()
        if body and self.command != "HEAD":
            self.wfile.write(body)

    def _authorized(self) -> bool:
        got = self.headers.get("Authorization", "")
        want = "Bearer " + self.token
        return bool(self.token) and hmac.compare_digest(got.encode(), want.encode())

    def _vault_path(self):
        m = re.match(r"^/v1/blob/([^/?#]+)$", self.path)
        if not m or not VAULT_RE.match(m.group(1)):
            return None
        return os.path.join(self.data_dir, m.group(1) + ".bin")

    def log_message(self, fmt, *args):  # keep logs short, never log bodies
        print("%s %s" % (self.address_string(), fmt % args), flush=True)

    # ---- routes ----------------------------------------------------------
    def do_GET(self):
        if self.path == "/v1/health":
            return self._send(200, b"ok", ctype="text/plain")
        if not self._authorized():
            return self._send(401, b"unauthorized", ctype="text/plain")
        path = self._vault_path()
        if not path:
            return self._send(404, b"not found", ctype="text/plain")
        with LOCK:
            if not os.path.exists(path):
                return self._send(404, b"no data yet", ctype="text/plain")
            with open(path, "rb") as f:
                data = f.read()
        return self._send(200, data, etag=etag_of(data))

    def do_PUT(self):
        if not self._authorized():
            return self._send(401, b"unauthorized", ctype="text/plain")
        path = self._vault_path()
        if not path:
            return self._send(404, b"not found", ctype="text/plain")
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > MAX_BYTES:
            return self._send(413, b"too large or empty", ctype="text/plain")
        body = self.rfile.read(length)
        if_match = self.headers.get("If-Match")
        if_none = self.headers.get("If-None-Match")
        with LOCK:
            exists = os.path.exists(path)
            if exists:
                with open(path, "rb") as f:
                    current = etag_of(f.read())
            else:
                current = None
            if if_none == "*" and exists:
                return self._send(412, b"exists", etag=current, ctype="text/plain")
            if if_match and if_match != current:
                return self._send(412, b"changed", etag=current, ctype="text/plain")
            fd, tmp = tempfile.mkstemp(dir=self.data_dir)
            with os.fdopen(fd, "wb") as f:
                f.write(body)
            os.replace(tmp, path)
        return self._send(200 if exists else 201, b"", etag=etag_of(body), ctype="text/plain")


def main():
    ap = argparse.ArgumentParser(description="SubWallet sync server")
    ap.add_argument("--host", default=os.environ.get("SUBWALLET_HOST", "0.0.0.0"))
    ap.add_argument("--port", type=int, default=int(os.environ.get("SUBWALLET_PORT", "8787")))
    ap.add_argument("--data", default=os.environ.get("SUBWALLET_DATA", "./data"))
    ap.add_argument("--token", default=os.environ.get("SUBWALLET_TOKEN", ""))
    args = ap.parse_args()
    if len(args.token) < 16:
        raise SystemExit("Set a token of at least 16 characters with --token or SUBWALLET_TOKEN.")
    os.makedirs(args.data, exist_ok=True)
    Handler.token = args.token
    Handler.data_dir = os.path.abspath(args.data)
    srv = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"SubWallet sync server on {args.host}:{args.port}, data in {Handler.data_dir}", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
