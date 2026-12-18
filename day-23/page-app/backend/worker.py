"""Scaffolding: a worker that connects to DATABASE_URL and REDIS_URL, reports, and waits."""

import os
import time

import psycopg
import redis

while True:
    for name, fn in (
        ("db", lambda: psycopg.connect(os.environ["DATABASE_URL"], connect_timeout=3).close()),
        ("cache", lambda: redis.from_url(os.environ["REDIS_URL"], socket_connect_timeout=3).ping()),
    ):
        try:
            fn()
            print(f"worker: {name} ok", flush=True)
        except Exception as e:  # noqa: BLE001
            print(f"worker: {name} error: {type(e).__name__}: {str(e).strip().splitlines()[0][:120]}", flush=True)
    time.sleep(10)
