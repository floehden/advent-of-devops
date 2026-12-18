"""The background worker: takes job ids from Redis, writes the result to Postgres.

It is attached to the data network only, so it can reach db and cache and nothing else. It touches
a heartbeat file on every loop; the container health check reads its age.
"""

import pathlib
import signal
import time

from common import HOST, QUEUE, cache, db

HEARTBEAT = pathlib.Path("/tmp/heartbeat")
running = True


def stop(*_):
    global running
    running = False


def main() -> None:
    signal.signal(signal.SIGTERM, stop)
    r = cache()
    print(f"worker on {HOST} waiting for jobs", flush=True)
    while running:
        HEARTBEAT.touch()
        try:
            item = r.brpop([QUEUE], timeout=2)
        except Exception as e:  # noqa: BLE001 - cache restarting: wait and retry
            print(f"cache: {type(e).__name__}", flush=True)
            time.sleep(1)
            continue
        if item is None:
            continue
        job_id = int(item[1])
        with db() as conn:
            row = conn.execute("SELECT text FROM jobs WHERE id = %s", (job_id,)).fetchone()
            if row is None:
                continue
            conn.execute(
                "UPDATE jobs SET status = 'done', result = %s, worker = %s, done_at = now() WHERE id = %s",
                (row[0].upper(), HOST, job_id),
            )
        print(f"job {job_id} done", flush=True)


if __name__ == "__main__":
    main()
