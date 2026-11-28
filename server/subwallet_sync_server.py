#!/usr/bin/env python3
"""SubWallet sync server.

A tiny, dependency-free blob store for SubWallet's cross-device sync.
The app encrypts everything on the device before uploading, so this server
only ever stores ciphertext; it never sees your subscriptions.

API (all requests except /v1/health need `Authorization: Bearer <token>`):
  GET  /v1/health              -> 200 "ok"
  GET  /v1/blob/<vault>        -> 200 body + ETag, or 404
  PUT  /v1/blob/<vault>        -> 200/201 + ETag
       If-Match: "<etag>"      -> only overwrite that version (else 412)
       If-None-Match: *        -> only create (else 412)
  GET  /v1/assist              -> {"enabled": true|false}
  POST /v1/assist              -> {"content": "..."}  (voice quick add)
       body: {"messages": [{"role": "system"|"user"|"assistant", "content": "..."}]}
       Forwarded to your OpenClaw Gateway's OpenAI-compatible endpoint, so the
       Gateway itself can stay on loopback. Unlike sync data, this text is not
       end-to-end encrypted: the server, OpenClaw and its model provider see it.

Run:
  SUBWALLET_TOKEN=change-me python3 subwallet_sync_server.py --port 8787 --data ./data

Voice quick add (optional), via OpenClaw on the same machine:
  OPENCLAW_TOKEN=<gateway token>                 required to turn it on
  OPENCLAW_URL=http://127.0.0.1:18789/v1/chat/completions   (default)
  OPENCLAW_MODEL=openclaw/default                (default; or openclaw/<agentId>)
"""

import argparse
import hashlib
import hmac
import json
import os
import re
import socket
import tempfile
import threading
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BYTES = 5 * 1024 * 1024
MAX_ASSIST_BYTES = 64 * 1024
ASSIST_TIMEOUT = 110
VAULT_RE = re.compile(r"^[a-f0-9]{16,64}$")
LOCK = threading.Lock()


def etag_of(data: bytes) -> str:
    return '"' + hashlib.sha256(data).hexdigest()[:32] + '"'


class Assistant:
    """Forwards quick-add requests to an OpenClaw Gateway (OpenAI-compatible)."""

    url = "http://127.0.0.1:18789/v1/chat/completions"
    token = ""
    model = "openclaw/default"

    @classmethod
    def enabled(cls) -> bool:
        return bool(cls.token and cls.url)

    @classmethod
    def complete(cls, messages):
        """Returns (http_status, dict) for the app."""
        payload = json.dumps({"model": cls.model, "stream": False, "messages": messages}).encode()
        req = urllib.request.Request(cls.url, data=payload, method="POST", headers={
            "Authorization": "Bearer " + cls.token,
            "Content-Type": "application/json",
        })
        # loopback / tailnet only: never route this through an HTTP proxy from the environment
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(req, timeout=ASSIST_TIMEOUT) as r:
                data = json.loads(r.read().decode("utf-8", "replace"))
        except urllib.error.HTTPError as e:
            detail = ""
            try:
                err = json.loads(e.read().decode("utf-8", "replace"))
                detail = (err.get("error") or {}).get("message", "") if isinstance(err.get("error"), dict) else str(err.get("error", ""))
            except Exception:
                pass
            hint = {401: "check OPENCLAW_TOKEN", 403: "check OPENCLAW_TOKEN",
                    404: "turn on gateway.http.endpoints.chatCompletions.enabled"}.get(e.code, "")
            msg = "OpenClaw answered %d" % e.code
            if detail:
                msg += ": " + detail[:300]
            if hint:
                msg += " (" + hint + ")"
            return 502, {"error": msg, "upstream": e.code}
        except (socket.timeout, TimeoutError):
            return 504, {"error": "OpenClaw took too long to answer"}
        except urllib.error.URLError as e:
            return 502, {"error": "Can't reach OpenClaw at %s (%s). Is the Gateway running?" % (cls.url, e.reason)}
        except (ValueError, OSError) as e:
            return 502, {"error": "Bad answer from OpenClaw: %s" % e}
        try:
            content = data["choices"][0]["message"].get("content") or ""
        except (KeyError, IndexError, TypeError, AttributeError):
            return 502, {"error": "OpenClaw's answer had no message"}
        if isinstance(content, list):  # content parts
            content = "".join(p.get("text", "") for p in content if isinstance(p, dict))
        return 200, {"content": content}


def valid_messages(body):
    msgs = body.get("messages") if isinstance(body, dict) else None
    if not isinstance(msgs, list) or not 1 <= len(msgs) <= 12:
        return None
    out = []
    for m in msgs:
        if not isinstance(m, dict) or m.get("role") not in ("system", "user", "assistant"):
            return None
        c = m.get("content")
        if not isinstance(c, str) or len(c) > 24000:
            return None
        out.append({"role": m["role"], "content": c})
    return out


class Handler(BaseHTTPRequestHandler):
    server_version = "SubWalletSync/1.1"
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

    def _json(self, code, obj):
        return self._send(code, json.dumps(obj, ensure_ascii=False).encode(), ctype="application/json; charset=utf-8")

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
        if self.path == "/v1/assist":
            return self._json(200, {"enabled": Assistant.enabled(), "model": Assistant.model})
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

    def do_POST(self):
        if not self._authorized():
            return self._send(401, b"unauthorized", ctype="text/plain")
        if self.path != "/v1/assist":
            return self._send(404, b"not found", ctype="text/plain")
        if not Assistant.enabled():
            return self._json(503, {"error": "Voice quick add is off on this server. Set OPENCLAW_TOKEN and restart it."})
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > MAX_ASSIST_BYTES:
            return self._json(413, {"error": "request too large or empty"})
        try:
            body = json.loads(self.rfile.read(length).decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            return self._json(400, {"error": "body must be JSON"})
        messages = valid_messages(body)
        if messages is None:
            return self._json(400, {"error": "expected {\"messages\": [...]}"})
        code, out = Assistant.complete(messages)
        return self._json(code, out)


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
    Assistant.token = os.environ.get("OPENCLAW_TOKEN", "").strip()
    Assistant.url = os.environ.get("OPENCLAW_URL", Assistant.url).strip()
    Assistant.model = os.environ.get("OPENCLAW_MODEL", Assistant.model).strip() or Assistant.model
    srv = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"SubWallet sync server on {args.host}:{args.port}, data in {Handler.data_dir}", flush=True)
    if Assistant.enabled():
        print(f"Voice quick add: on, via {Assistant.url} ({Assistant.model})", flush=True)
    else:
        print("Voice quick add: off (set OPENCLAW_TOKEN to turn it on)", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
