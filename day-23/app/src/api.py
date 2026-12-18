"""The backend API: reached only through the frontend, and the only service that talks to both
the frontend's network and the data network.

  GET  /healthz         liveness, no dependencies (the container health check)
  GET  /api/health      database and cache reachable, plus the replica's hostname
  POST /api/jobs        {"text": "..."} -> a row in Postgres, its id queued in Redis
  GET  /api/jobs/<id>   the row, with the worker's result once it ran
"""

import json
import os
import re
import signal
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from common import HOST, QUEUE, cache, db

JOB_PATH = re.compile(r"^/api/jobs/(\d+)$")
MAX_BODY = 4096
redis_client = cache()


def check_db() -> str:
    try:
        with db() as conn:
            conn.execute("SELECT 1")
        return "ok"
    except Exception as e:  # noqa: BLE001 - reported to the caller, not raised
        return f"error: {type(e).__name__}"


def check_cache() -> str:
    try:
        redis_client.ping()
        return "ok"
    except Exception as e:  # noqa: BLE001
        return f"error: {type(e).__name__}"


class Handler(BaseHTTPRequestHandler):
    server_version = "day23-api"
    sys_version = ""

    def log_message(self, fmt, *args):  # one line per request on stdout, without the client IP
        sys.stdout.write(f"{self.command} {self.path} {args[1] if len(args) > 1 else ''}\n")
        sys.stdout.flush()

    def send_json(self, code: int, body: dict) -> None:
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Served-By", HOST)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # noqa: N802 - http.server's naming
        if self.path == "/healthz":
            return self.send_json(200, {"status": "ok"})
        if self.path == "/api/health":
            checks = {"db": check_db(), "cache": check_cache()}
            ok = all(v == "ok" for v in checks.values())
            return self.send_json(200 if ok else 503, {"status": "healthy" if ok else "unhealthy", **checks, "host": HOST})
        m = JOB_PATH.match(self.path)
        if m:
            with db() as conn:
                row = conn.execute(
                    "SELECT id, text, status, result, worker FROM jobs WHERE id = %s", (int(m.group(1)),)
                ).fetchone()
            if row is None:
                return self.send_json(404, {"error": "no such job"})
            keys = ("id", "text", "status", "result", "worker")
            return self.send_json(200, dict(zip(keys, row)))
        return self.send_json(404, {"error": "not found"})

    def do_POST(self):  # noqa: N802
        if self.path != "/api/jobs":
            return self.send_json(404, {"error": "not found"})
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            return self.send_json(413, {"error": "body too large"})
        try:
            text = str(json.loads(self.rfile.read(length) or b"{}")["text"])
        except (ValueError, KeyError, TypeError):
            return self.send_json(400, {"error": 'expected {"text": "..."}'})
        with db() as conn:
            job_id = conn.execute(
                "INSERT INTO jobs (text, api) VALUES (%s, %s) RETURNING id", (text, HOST)
            ).fetchone()[0]
        redis_client.lpush(QUEUE, job_id)
        return self.send_json(201, {"id": job_id, "status": "queued", "host": HOST})


def main() -> None:
    server = ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "3000"))), Handler)
    signal.signal(signal.SIGTERM, lambda *_: server.shutdown())
    print(f"api on {HOST} listening on {server.server_address[1]}", flush=True)
    # shutdown() blocks until serve_forever returns, so it can't run in the thread that serves.
    t = threading.Thread(target=server.serve_forever)
    t.start()
    t.join()


if __name__ == "__main__":
    main()
