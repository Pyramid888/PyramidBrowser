#!/usr/bin/env python3
"""Serveur de synchronisation / Drop pour PyramidBrowser (bibliothèque standard uniquement).

Le serveur ne reçoit que des blobs chiffrés côté client (AES-256-GCM, clé dérivée de la phrase secrète) :
il ne peut ni lire ni modifier vos données. Placez-le derrière HTTPS (Caddy, nginx, Traefik…).

Usage :  python3 sync_server.py --port 8787 --data ./data [--token MON_JETON]
"""
import argparse
import json
import os
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BODY = 40 * 1024 * 1024
UID_RE = re.compile(r"^[0-9a-f]{32}$")
DEV_RE = re.compile(r"[^A-Za-z0-9._\- ]")
lock = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    server_version = "PyramidSync/1.0"
    data_dir = "./data"
    token = ""

    def log_message(self, fmt, *args):
        pass

    def _auth(self):
        if not self.token:
            return True
        return self.headers.get("Authorization", "") == "Bearer " + self.token

    def _send(self, code, body=b"", ctype="text/plain"):
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length", "0"))
        if n > MAX_BODY:
            return None
        return self.rfile.read(n)

    def _parts(self):
        p = [x for x in self.path.split("?")[0].split("/") if x]
        if len(p) < 3 or p[0] != "v1" or not UID_RE.match(p[2] if len(p) > 2 else ""):
            return None
        return p

    def _path(self, *parts):
        path = os.path.join(self.data_dir, *parts)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        return path

    def do_GET(self):
        if not self._auth():
            return self._send(401, "unauthorized")
        p = self._parts()
        if not p:
            return self._send(404, "not found")
        kind, uid = p[1], p[2]
        with lock:
            if kind == "vault":
                f = self._path("vault", uid + ".blob")
                if not os.path.exists(f):
                    return self._send(404, "none")
                return self._send(200, open(f, "rb").read())
            if kind == "devices":
                d = os.path.join(self.data_dir, "devices", uid)
                names = sorted(os.listdir(d)) if os.path.isdir(d) else []
                now = time.time()
                alive = [n for n in names if now - os.path.getmtime(os.path.join(d, n)) < 60 * 60 * 24 * 60]
                return self._send(200, json.dumps(alive), "application/json")
            if kind == "drop" and len(p) >= 4:
                dev = DEV_RE.sub("_", p[3])
                d = os.path.join(self.data_dir, "drop", uid, dev)
                items = []
                if os.path.isdir(d):
                    for n in sorted(os.listdir(d)):
                        fp = os.path.join(d, n)
                        items.append(open(fp, "r").read())
                        os.remove(fp)
                return self._send(200, json.dumps(items), "application/json")
        self._send(404, "not found")

    def do_PUT(self):
        if not self._auth():
            return self._send(401, "unauthorized")
        p = self._parts()
        if not p:
            return self._send(404, "not found")
        kind, uid = p[1], p[2]
        body = self._body()
        if body is None:
            return self._send(413, "too large")
        with lock:
            if kind == "vault":
                with open(self._path("vault", uid + ".blob"), "wb") as f:
                    f.write(body)
                return self._send(204)
            if kind == "devices" and len(p) >= 4:
                dev = DEV_RE.sub("_", p[3])
                f = self._path("devices", uid, dev)
                open(f, "a").close()
                os.utime(f, None)
                return self._send(204)
        self._send(404, "not found")

    def do_POST(self):
        if not self._auth():
            return self._send(401, "unauthorized")
        p = self._parts()
        if not p or p[1] != "drop" or len(p) < 4:
            return self._send(404, "not found")
        body = self._body()
        if body is None:
            return self._send(413, "too large")
        dev = DEV_RE.sub("_", p[3])
        with lock:
            name = "%d-%d.blob" % (int(time.time() * 1000), os.getpid())
            with open(self._path("drop", p[2], dev, name), "wb") as f:
                f.write(body)
        self._send(204)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=8787)
    ap.add_argument("--data", default="./data")
    ap.add_argument("--token", default=os.environ.get("PYRAMID_SYNC_TOKEN", ""))
    a = ap.parse_args()
    Handler.data_dir = a.data
    Handler.token = a.token
    os.makedirs(a.data, exist_ok=True)
    print("PyramidSync sur http://%s:%d (données : %s)" % (a.host, a.port, a.data))
    ThreadingHTTPServer((a.host, a.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
