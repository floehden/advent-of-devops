# Scaffolding for the page's compose files

The page's `docker-compose.yml` builds `./backend` (an API on port 3000 that also runs
`python worker.py`) and mounts `./frontend`, `./nginx.conf` and `./init-db.sql`, but the page has
no such app. These files are the smallest app that fits, so `verify-page.sh` can run the page's
files unchanged. They are mine, not the page's.

- `backend/`: `server.py` answers `/health` (alive) and `/api/health` (database and Redis
  reachable, using `DATABASE_URL` and `REDIS_URL` exactly as the page sets them); `worker.py`
  connects to both and waits. The image includes `curl` and `nc`, because the page's health check
  and test script call them.
- `frontend/index.html`: a static page.
- `init-db.sql`: one table.
