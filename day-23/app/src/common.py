"""Settings and connections shared by the API and the worker.

Every address is a Compose service name, resolved by Docker's DNS server on the networks the
container is attached to. Nothing here knows an IP address.
"""

import os
import socket

import psycopg
import redis

HOST = socket.gethostname()
QUEUE = "jobs"


def _password() -> str:
    with open(os.environ.get("DB_PASSWORD_FILE", "/run/secrets/db_password"), encoding="utf-8") as f:
        return f.read().strip()


def db() -> psycopg.Connection:
    return psycopg.connect(
        host=os.environ.get("DB_HOST", "db"),
        port=int(os.environ.get("DB_PORT", "5432")),
        dbname=os.environ.get("DB_NAME", "app"),
        user=os.environ.get("DB_USER", "app"),
        password=_password(),
        connect_timeout=3,
        autocommit=True,
    )


def cache() -> redis.Redis:
    return redis.Redis(
        host=os.environ.get("REDIS_HOST", "cache"),
        port=int(os.environ.get("REDIS_PORT", "6379")),
        socket_connect_timeout=3,
        socket_timeout=10,
        decode_responses=True,
    )
