"""Scaffolding: an API that uses DATABASE_URL and REDIS_URL as the page sets them."""

import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import psycopg
import redis


def check(fn):
    try:
        fn()
        return "ok"
    except Exception as e:  # noqa: BLE001
        return f"error: {type(e).__name__}: {str(e).strip().splitlines()[0][:120]}"


def db():
    with psycopg.connect(os.environ["DATABASE_URL"], connect_timeout=3) as conn:
        conn.execute("SELECT 1")


def cache():
    redis.from_url(os.environ["REDIS_URL"], socket_connect_timeout=3).ping()


class Handler(BaseHTTPRequestHandler):
    def send_json(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # noqa: N802
        if self.path == "/health":
            return self.send_json(200, {"status": "healthy"})
        if self.path == "/api/health":
            checks = {"db": check(db), "cache": check(cache)}
            ok = all(v == "ok" for v in checks.values())
            return self.send_json(200 if ok else 503, {"status": "healthy" if ok else "unhealthy", **checks})
        return self.send_json(404, {"error": "not found"})


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "3000"))), Handler).serve_forever()
