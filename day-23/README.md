# Day 23 – Container Networking Puzzle

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-23>
> **Difficulty:** Advanced · **Topic:** Docker

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Five containers on three Docker networks, each container on exactly the networks it needs:

```
                 127.0.0.1:8080 (only published port)
                        │
            ┌───────────┴──────────┐   edge   (bridge; internet, needed to publish a port)
            │ frontend (nginx)     │
            └───────────┬──────────┘   app    (internal: no internet)
            ┌───────────┴──────────┐
            │ backend (Python API) │   1..n replicas: docker compose up -d --scale backend=3
            └───────────┬──────────┘   data   (internal: no internet)
        ┌───────────────┼───────────────┐
   ┌────┴─────┐   ┌─────┴────┐   ┌──────┴──────┐
   │ db       │   │ cache    │   │ worker      │
   │ Postgres │   │ Redis    │   │ (Python)    │
   └──────────┘   └──────────┘   └─────────────┘
```

A job travels the whole way: the browser posts it to the frontend, nginx passes it to a backend
replica, the backend writes it to Postgres and queues its id in Redis, the worker picks it up and
writes the result back. [verify.sh](verify.sh) checks that every path that should work does, and
that every path that shouldn't, doesn't: by DNS name, by IP address and to the internet.

## Today's Challenge

### Description

Your multi-container application has networking issues: containers can't communicate, DNS isn't
resolving, and port conflicts are causing failures. Time to master Docker networking through
hands-on problem-solving.

### Task

Solve container networking challenges: create custom Docker networks, enable
container-to-container communication, configure service discovery, troubleshoot networking
issues and implement network isolation.

### Targets

- [x] All containers can communicate: a job goes frontend → backend → Postgres and Redis →
  worker → Postgres and back; each service reaches what it needs
- [x] DNS resolution working: service names through Docker's DNS server; each container resolves
  only the names on its own networks
- [x] Port mapping configured correctly: one published port, `127.0.0.1:8080` → the frontend;
  nothing else is published (or can be, see [What the tests found](#what-the-tests-found))
- [x] Network isolation implemented: `app` and `data` are internal (no internet, no DNS for
  outside names); the frontend can't resolve or reach the database. Between bridge networks it
  depends on the engine: Docker Engine drops the traffic, OrbStack doesn't
- [x] No port conflicts: setup.sh stops with a clear message when the port is taken; a second
  copy of the stack runs next to the first with another project name and port

### Sample app (from the page)

[page/docker-compose.broken.yml](page/docker-compose.broken.yml): nginx on port 80, a backend
that asks for `db` and `cache`, services called `database` and `redis`, and a worker that depends
on the backend instead of on the database.

### Solution and validation (from the page)

- **Fixed compose file** ([page/docker-compose.yml](page/docker-compose.yml)): three networks
  (`database-net` internal), service names that match, `container_name` for every service,
  health checks, `depends_on` with conditions, the frontend on port 8080, and
  [page/nginx.conf](page/nginx.conf) proxying `/api` to `backend-api:3000`.
- **Networks by hand** ([page/networks.sh](page/networks.sh)) with fixed subnets, a
  [debug container](page/debug-container.sh) with netshoot and [commands](page/debug-commands.sh)
  to run in it.
- **More examples**: [isolated-services.yml](page/isolated-services.yml) (public, private and
  admin networks with Adminer), [host network](page/host-network.yml),
  [container network](page/container-network.yml), [static IP](page/static-ip.yml).
- **Test and validation**: [page/test-network.sh](page/test-network.sh),
  [page/deploy-and-test.sh](page/deploy-and-test.sh), [page/monitor.sh](page/monitor.sh) and
  a [checklist](page/checklist.sh).

## Key concepts

### User-defined networks and Docker's DNS server

On a network created by Compose or `docker network create`, every container gets
`nameserver 127.0.0.11` in `/etc/resolv.conf`. That's Docker's DNS server: it answers with the
IPs of containers that share a network with the one asking, by service name, container name and
alias. A name on a network you're not on doesn't exist for you (`NXDOMAIN`), which is the first
layer of isolation. The default `bridge` network has no such DNS, which is why "don't use the
default bridge" is good advice.

When a service has several replicas, the name returns one A record per replica. A record exists
while the container runs: Docker removes it when the process has exited, not when it receives
SIGTERM (measured, see [What the tests found](#what-the-tests-found)).

### Internal networks

`internal: true` creates a bridge without a route out: containers on it talk to each other and
to nothing else. No internet, and Docker's DNS server doesn't forward outside names either.
There's a catch: a port can only be published through a network that isn't internal. A
container that's only on internal networks can declare `ports:`, and Docker accepts it without
a warning and publishes nothing.

### Isolation between networks

Two containers on different networks have no DNS for each other. Whether they can still connect
by IP is up to the engine: Docker Engine on Linux adds firewall rules that drop traffic between
bridge networks. That's the second layer, and it's a feature of the engine, not of the compose
file.

### Publishing, exposing, and the interface you bind

`ports: "8080:80"` publishes on every interface of the host, so on a laptop in a café the app is
reachable from the café's network. `127.0.0.1:8080:80` publishes on the loopback interface only.
`expose:` publishes nothing; it's documentation (containers on the same network reach every port
anyway).

### Service name or container name

Compose names containers `<project>-<service>-<n>` and registers the service name in DNS.
`container_name` replaces the generated name with a fixed one. Docker requires container names
to be unique on the host, so a fixed name means: no `--scale`, and no second copy of the stack.

### nginx and DNS

nginx resolves the hosts in an `upstream` block **once, at startup**. If a name doesn't resolve
then, nginx doesn't start. Afterwards it keeps the IPs it found: new replicas stay unknown and a
recreated container with a new IP is lost. Since 1.27.3 open-source nginx can re-resolve: a
`resolver` plus `server ... resolve` in an upstream with a `zone`.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Networks | frontend-net, backend-net, database-net (internal) | edge, app (internal), data (internal) | the backend needs no internet either; only the network that publishes a port must have a way out |
| Database login | `DATABASE_URL=postgresql://db:5432/mydb` (no user, no password), `${DB_PASSWORD}` from the environment | user and database name in the environment, password in a Compose secret created by setup.sh | the page's backend can't log in, and without `DB_PASSWORD` the database doesn't start |
| Names | `container_name` on every service | Compose's generated names; service names in DNS | `--scale` and a second copy of the stack |
| Port | `8080:80` (all interfaces) | `127.0.0.1:${FRONTEND_PORT:-8080}:8080`, checked before start | not reachable from the network; a taken port gives a clear message instead of a half-started stack |
| nginx upstream | `backend-api:3000` twice, resolved at startup | `backend:3000 resolve` with Docker's DNS server, `max_fails=0` | nginx starts without the backend, finds new replicas, and one 503 doesn't take the backend out for 10 s |
| Images | `nginx:alpine`, `postgres:15-alpine`, `redis:7-alpine` | Chainguard nginx 1.31.11, Postgres 18.7, Redis 8.12.2, Python 3.14.11, pinned by digest | current versions; nginx as non-root and without known vulnerabilities (see below) |
| Hardening | – | read-only root filesystem, all capabilities dropped and `no-new-privileges` for frontend, backend and worker | the three services that are ours |
| Backend | not shown (`build: ./backend`, `NODE_ENV`, `python worker.py`) | a Python API and worker in [app/](app/), dependencies pinned with hashes | the page's compose file mixes Node.js and Python hints |
| Test script | `sleep 10`, then checks that print ❌ but never fail | `docker compose up --wait`, [verify.sh](verify.sh) exits non-zero on any failed check | see [Comparison](#comparison-with-the-reference-solution) |

## Tools

| Tool | Version | For |
|---|---|---|
| Docker Engine, Docker Compose | 29.8 (OrbStack), v5.5.0 | everything |
| nginx (cgr.dev/chainguard/nginx, `latest-dev`) | 1.31.11 | frontend |
| Python, psycopg, redis-py | 3.14.11, 3.3.10, 7.4.1 | backend and worker |
| PostgreSQL, Redis | 18.7, 8.12.2 | database and queue |
| netshoot | v0.17 | probes in verify.sh |

## How to verify

```bash
cd day-23
./setup.sh                 # password, port check, build, start, wait for healthy (about 40 s cold)
open http://127.0.0.1:8080 # queue a job in the browser

./verify.sh                # 53 checks, about 1 minute
./mutate.sh db-on-app      # then ./verify.sh must fail; also data-external, publish-db,
./mutate.sh restore        #   page-upstream, container-name

docker compose up -d --scale backend=3   # nginx spreads requests within seconds
COMPOSE_PROJECT_NAME=other FRONTEND_PORT=8081 ./setup.sh   # a second copy

./setup.sh down            # containers, networks, volumes
./verify-page.sh           # the page's files (needs ports 80 and 8080 free, about 2 minutes)
```

Requires Docker with Compose, curl, jq and python3.

---

## My solution

### Files

| File | What |
|---|---|
| [compose.yaml](compose.yaml) | five services, three networks, a secret, two volumes |
| [frontend/](frontend/) | nginx config (runtime DNS for the backend) and the page |
| [app/](app/) | API and worker in one image; [requirements.txt](app/requirements.txt) with hashes |
| [db/init.sql](db/init.sql) | the jobs table |
| [setup.sh](setup.sh) | password, port check, start, wait; `down` |
| [verify.sh](verify.sh), [mutate.sh](mutate.sh) | the checks; break the stack on purpose with a `compose.override.yaml` |
| [verify-page.sh](verify-page.sh), [page-app/](page-app/) | run the page's files; the smallest app that fits its compose file |
| [page/](page/) | the page's code blocks, unchanged |

### Design decisions

- **A network per trust boundary, not per tier.** `edge` is the only way in and the only one
  with a way out. `app` connects nginx with the API; `data` connects whoever needs the database
  or the queue. The backend is on two networks and is the only bridge between them.
- **Names, never addresses.** No fixed subnets, no static IPs, no `container_name`: Docker picks
  subnets that don't collide, Compose picks names that don't collide, DNS does the rest. That's
  what makes "no port conflicts" hold for a second copy, not only for the first.
- **nginx asks DNS at request time.** With `resolve` the upstream follows the containers:
  scaling, recreating and starting order stop mattering. `max_fails=0` because Docker's DNS
  already drops containers that are gone, and nginx's own bookkeeping turned one bad answer into
  ten seconds of 502s on Day 22.
- **The password is a file.** setup.sh generates it into `.state/` (ignored by git); Postgres and
  the API read it from `/run/secrets/db_password`. It's never in the environment or in
  `docker inspect`.
- **Isolation is tested from outside.** verify.sh doesn't trust the compose file: it starts
  netshoot containers on each network and tries to connect, and every "can't reach" check has a
  "can reach" control next to it, so a broken probe can't pass as isolation.

### Results

On a MacBook (Apple silicon, OrbStack 29.8), `verify.sh` passes **53 of 53** in about one
minute. Four further checks are reported as KNOWN on OrbStack (see below). setup.sh takes about
40 s from an empty cache and 13 s with images built.

| Check | Result |
|---|---|
| networks | edge, app (internal), data (internal); each service on exactly its networks |
| DNS | frontend resolves only `backend`; worker and db don't resolve `frontend` |
| egress | app and data: no TCP to 1.1.1.1:443, no answer for example.com; edge: both (control) |
| by IP | from app, the database is unreachable; from edge: KNOWN on OrbStack |
| scaling | 3 replicas served in the first second after `--scale backend=3`; 0–1 of about 290 requests failed over 1 → 3 → 1 |
| start order | nginx healthy while no backend exists (502 for `/api/`), the backend served 2–6 s after it starts, nothing reloaded (`resolver_timeout 2s`, see below) |
| conflicts | a taken port stops setup.sh before anything is created; a second copy on port 18081 runs next to the first |

**Mutations** ([mutate.sh](mutate.sh)), each with verify.sh afterwards:

| Mutation | Failed checks |
|---|---|
| `db-on-app`: the database also on `app` | 3: networks, and the frontend and the database resolve each other |
| `data-external`: `data` not internal | 3: networks, TCP and DNS to the internet |
| `publish-db`: `127.0.0.1:15432:5432` on the database | 1: the declared port (it isn't actually published, see below) |
| `page-upstream`: the page's upstream, resolved at startup | 8: nginx exits because `backend` doesn't exist yet, the stack never gets healthy, no scaling, no second copy |
| `container-name`: `container_name: backend-api` | 4: config, scaling, the second copy |

After `restore`, 53 of 53 again.

**CI** ([run 50325067220](https://github.com/floehden/advent-of-devops/actions/runs/50325067220),
GitHub runner, Docker Engine 29.4.2, all three jobs green in 10 minutes):

- verify.sh **57 of 57**: the 53 above plus the four isolation checks that are KNOWN on OrbStack.
  From `edge` and from the second copy's network, the database, the backend and the frontend
  are unreachable by IP. Scaling 1 → 3 → 1: 1 of 453 requests failed; the backend was served 3 s
  after it started.
- The mutations failed 3, 3, 1, 8 and 4 checks, the same as on the Mac. `publish-db` wasn't
  published on Docker Engine either. After `restore`, 57 of 57 again.
- verify-page.sh **35 of 35**, with the same 503 followed by four 502s from the page's nginx.
- The first run ([50323167326](https://github.com/floehden/advent-of-devops/actions/runs/50323167326))
  failed 4 checks: nginx's 30 s DNS timeout, see below.
- With Chainguard's nginx instead of nginx-unprivileged 1.29
  ([run 50357829643](https://github.com/floehden/advent-of-devops/actions/runs/50357829643)):
  the same results, 57 of 57, mutations 3, 3, 1, 8 and 4, the page's files 35 of 35.

### What the tests found

- **On OrbStack, networks don't isolate each other.** A netshoot container on `edge` connects to
  the database on `data` and to the backend on `app` by IP, and so does a container on another
  project's network. DNS still isolates (`NXDOMAIN`), and the internal networks still have no
  route out, but anything on a non-internal network reaches every container. On a stock Docker
  Engine 29.10 (Docker-in-Docker, same tests) both connections are dropped, and on the GitHub
  runner's Docker Engine 29.4.2 all four checks pass. verify.sh reports them as KNOWN on OrbStack
  and as failures anywhere else.
- **A port on an internal-only container is silently ignored.** `ports: ["127.0.0.1:15432:5432"]`
  on the database: Compose shows it in the config, Docker stores the binding, nothing listens on
  15432, no warning. The same on OrbStack and on Docker Engine 29.4.2 in CI. Safe here, but a check that only looks at what's published wouldn't see that
  someone tried. verify.sh now checks the declared ports too; my first version let this mutation
  pass.
- **Scaling down loses about one request.** With 3 replicas scaled to 1, nginx keeps the removed
  replicas until its DNS cache expires (`valid=2s`). A connection to a removed container isn't
  refused, it times out; the first version (5 s cache, 2 s connect timeout) failed one request per
  scale-down after 2–3 s. With a 500 ms connect timeout, the failed request still happens about
  four times in five, but faster (1 s). A drain on SIGTERM doesn't help: Docker keeps a stopping
  container in DNS until its process exits, so there's no window in which nginx could learn about
  it first. verify.sh allows 2 failed requests for 1 → 3 → 1.
- **nginx waits 30 s for a DNS server that doesn't answer.** The first CI run failed 4 checks,
  all of them "the backend isn't served" right after nginx had started without one. While no
  backend exists, Docker's DNS server doesn't know the name and passes the question on to the
  host's DNS servers. If they don't answer, nginx waits `resolver_timeout`, 30 s by default,
  before it asks again. Reproduced in Docker-in-Docker with an upstream DNS server that doesn't
  answer: the backend was served 30 s after it started, every time; with `resolver_timeout 2s`,
  after 4 s. With a DNS server that answers, it was 2–3 s either way, which is why OrbStack and
  a first Docker-in-Docker run didn't show it. That the runner's DNS servers don't answer is the
  explanation that fits the 30 s; I didn't look at its DNS traffic.
- **Docker's DNS keeps a stopping container until it exits.** Measured with a backend that kept
  serving for 4 s after SIGTERM: its A record stayed for those 4 s and disappeared with the exit.

### My mistakes

- **Assuming isolation between networks.** I wrote "from edge, the database is unreachable" as a
  plain check and expected it to pass. It failed on OrbStack, and only a run on a stock engine
  showed that the check was right and the engine was the difference.
- **A check that only looked at the result.** The ports check compared what Docker published.
  The `publish-db` mutation declared a port, Docker published nothing, and verify.sh passed. The
  mutation found the gap.
- **jq's `.` changes inside a pipe.** The image pin check used `$built | contains(" " + . + " ")`,
  where `.` was `$built` itself, not the image. It flagged the locally built image as unpinned;
  `.image as $i` fixed it.
- **A drain that couldn't work.** I added "keep serving 4 s after SIGTERM" to the API before
  checking when Docker removes the DNS record. The measurement showed it removes it at exit, so
  the drain only delayed shutdown; it's gone again.
- **Only testing with a DNS server that answers.** Locally the backend was always found within
  seconds; the first CI run showed that this depended on DNS servers outside the stack. The
  reproduction needed an upstream DNS server that doesn't answer, not a second engine.
- **Guessing the page's messages.** My first verify-page.sh expected an error from
  `--scale backend=2` (Compose only warns and keeps one replica), a different text for the unset
  `DB_PASSWORD` warning, and a network count that other projects on the host inflated.
- **The page's test script started a second stack.** verify-page.sh used `docker compose -p
  day23-page`; the page's test-network.sh runs plain `docker compose up -d`, so it started a
  second project named after the temporary directory, which failed on the fixed container names
  and left three networks and two volumes behind. I removed them; verify-page.sh now sets
  `COMPOSE_PROJECT_NAME` so both mean the same stack, and cleans up after itself.
- **An outdated nginx image.** I started with `nginxinc/nginx-unprivileged:1.29-alpine`. On Day 24
  Trivy found 77 fixable HIGH/CRITICAL vulnerabilities in it: that tag had stopped getting
  updates at Alpine 3.23.4, and even the newest tag, 1.31.7-alpine, had 33. The frontend now
  uses Chainguard's nginx 1.31.11 with 0 findings. It's the `-dev` variant, because the health
  check needs `wget`.
- **A DNS check that a missing tool could pass.** verify.sh ran `getent hosts` inside each
  service. Chainguard's nginx has no `getent`, so "the frontend doesn't resolve db" passed
  without asking anything; only "the frontend resolves backend" failed. verify.sh now resolves
  from a netshoot container in the service's network namespace, with the same Docker DNS
  server, so the tool is always there.

### Comparison with the reference solution

Run by [verify-page.sh](verify-page.sh), unchanged files with my scaffolding for the backend the
page doesn't show: **35 of 35 checks** confirm the behaviour below.

| Page | What happened |
|---|---|
| broken compose file | as described: the backend can't resolve `db` or `cache` (the services are `database` and `redis`); everything is on one default network. Port 80 was free here, so the "port conflict" didn't happen |
| fixed compose file, `DB_PASSWORD` unset | Compose warns and uses an empty string; Postgres refuses to initialise ("superuser password is not specified"); `up -d` fails |
| fixed compose file, `DB_PASSWORD` set | nginx exits at once: `host not found in upstream "backend-api:3000"`; the backend is still waiting for the database. No restart policy, so it stays down |
| `DATABASE_URL=postgresql://db:5432/mydb` | the backend can't log in: `fe_sendauth: no password supplied`. Redis works (no password) |
| test-network.sh | its own `docker compose up -d` restarts the crashed nginx, so the crash goes unnoticed. It prints ❌ for the backend through the proxy, then "Tests complete" and exits 0. Its database check is `nc -zv db 5432`, a TCP connect, which passes although no login works |
| nginx upstream: `backend-api:3000` twice, `proxy_next_upstream ... http_503` | one 503 from the backend counts as a failure for both (identical) servers: the next requests get 502 "no live upstreams" for 10 s. The second line doesn't load-balance anything: one name, one container |
| frontend health check `wget http://localhost/health` | fails: `localhost` is tried as `::1` first and nginx listens on IPv4 only; `127.0.0.1` works |
| isolation | right where it's set: the frontend can't resolve the database, the worker has no internet. The backend has internet (`backend-net` isn't internal) |
| port 8080 | published on `0.0.0.0`, all interfaces |
| `container_name` everywhere | `--scale backend=2` warns and keeps one replica; a second copy (`-p day23-page2`) fails: the names are taken |
| checklist: `docker network inspect backend-net` | fails: Compose calls it `day23-page_backend-net`. The `grep` for the three names matches, as a substring |
| networks.sh + debug container | creates `backend-net` next to Compose's network, not the same one: `nslookup backend-api` from netshoot on it gives NXDOMAIN |
| static-ip.yml | fails while networks.sh's `frontend-net` holds 172.20.0.0/16 ("overlaps"); a fixed subnet is a port conflict for networks |
| isolated-services.yml | the database (no password) exits; Adminer bridges the internal `admin` network to `public` and is published on all interfaces |

Not run: host network mode, container network mode and the monitoring commands.

What the page gets right: custom networks instead of the default bridge, service names for
discovery, an internal network for the data tier, health checks with `depends_on` conditions,
and the debugging order (name, IP, port, connection).

### Learnings

- **Isolation is a property of the engine, not only of the compose file.** The same compose file
  isolates on Docker Engine and doesn't on OrbStack. Test it where it runs, from outside, with a
  control that proves the probe works.
- **DNS is the service discovery, so DNS timing is the failure mode.** nginx resolving once,
  nginx caching for 5 s, nginx waiting 30 s for an outside DNS server, Docker removing a record at
  exit: every outage today was about when a name changes, not whether it resolves.
- **Fixed names are conflicts waiting to happen.** `container_name`, fixed subnets, fixed host
  ports: each works once and breaks the second copy.
- **A test script that can't fail isn't a test.** The page's script prints ❌ and exits 0, and
  restarts what it's supposed to check.

## Resources

- [Docker networking overview](https://docs.docker.com/engine/network/),
  [bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/)
- [Networking in Compose](https://docs.docker.com/compose/how-tos/networking/),
  [Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)
- [nginx upstream module: `resolve`, `max_fails`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolve)
- [netshoot](https://github.com/nicolaka/netshoot)
