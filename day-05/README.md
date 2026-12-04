# Day 05 – Debug a Broken Container

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-5>
> **Difficulty:** Beginner · **Topic:** Docker

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Days 1–4 were about building things well. Day 5 is about what to do when something is broken
and you didn't build it. Debugging containers is a core DevOps skill: the error messages are
often short, the container may be gone before you can look inside, and the real cause can be in
the image, the configuration or the app.

The goal isn't only to get it working. It's to find the **root cause** with a repeatable method
and **document** it, so the next person (or you, in six months) doesn't have to debug it again.

## Today's Challenge

### Scenario

Your application container keeps crashing immediately after startup. The logs show cryptic
errors, and you need to figure out what's wrong. This is a common scenario in production
environments where containers fail due to configuration issues, missing dependencies, or
runtime errors.

### Task

Debug and fix a broken Docker container that crashes on startup.

### Requirements

- [ ] Identify why the container is crashing
- [ ] Fix the underlying issue
- [ ] Verify the container runs successfully
- [ ] Document the root cause

### Targets

- Container starts and stays running
- Application responds to health checks
- No errors in container logs
- Root cause identified and documented

### Sample app

| File | Content |
|---|---|
| [Dockerfile.broken](Dockerfile.broken) | the broken Dockerfile from the challenge, unchanged, kept for reference |
| [Dockerfile](Dockerfile) | starts as an identical copy: **this is the one to fix** |
| [server.js](server.js) | Express app: `GET /` and `GET /health` on `PORT` (default 3000), unchanged |
| [package.json](package.json) | from the challenge, unchanged |
| [package-lock.json](package-lock.json) | generated (Express 4.22.3), so a fix can use `npm ci` |

> **Note:** the challenge describes a container that crashes on startup. With today's base image
> (`node:24-alpine`, npm 11.21), the first symptom already shows up during `docker build`.
> That's part of the puzzle: older tool versions failed later, and more quietly.

---

## Key concepts: a debugging toolkit

### 1. A method instead of guessing

```
reproduce ──▶ observe ──▶ form a hypothesis ──▶ test it ──▶ fix ──▶ verify ──▶ document
    ▲                                              │
    └────────────── hypothesis was wrong ──────────┘
```

- **Reproduce** the problem reliably, ideally from a clean state (`--no-cache`, no leftover
  containers).
- **Change one thing at a time.** If you fix three things at once, you don't know which one was
  the cause.
- **Don't trust comments.** The broken Dockerfile has comments that point at problems. Treat them
  as the previous developer's claims and check each one: some may be right, some may not.

### 2. Where did it fail: build or run?

| Phase | Symptom | First tool |
|---|---|---|
| Build | `docker build` stops with an error | read the failing step, rebuild with `--progress=plain --no-cache` |
| Start | the container exits right away | `docker ps -a` (exit code), `docker logs` |
| Run | it runs but doesn't work | `docker logs`, `docker exec`, `curl` from outside and inside |

### 3. Exit codes tell you what kind of failure it was

`docker ps -a` shows `Exited (<code>)`. The code narrows down the cause:

| Exit code | Usually means |
|---|---|
| `0` | the main process finished normally (for a server, that's still wrong: it should keep running) |
| `1` | the app itself failed: an uncaught error, a missing module, a bad config |
| `125` | Docker couldn't run the container (bad `docker run` flags) |
| `126` | the command was found but isn't executable (permissions) |
| `127` | the command wasn't found (typo in `CMD`, missing binary, wrong `PATH`) |
| `137` | killed with `SIGKILL`: out of memory (`OOMKilled: true` in `docker inspect`) or `docker kill` |
| `139` | segmentation fault in native code |
| `143` | stopped with `SIGTERM`, e.g. by `docker stop` |

### 4. The commands

```bash
# What happened?
docker ps -a                                   # status and exit code, including stopped containers
docker logs <container>                        # stdout/stderr of the main process
docker inspect <container> --format '{{json .State}}'   # exit code, OOMKilled, error, health
docker events --filter container=<container>   # live: create, start, die, health_status, ...

# Look inside an image without its CMD (works even if the app crashes on start)
docker run --rm -it --entrypoint sh <image>
#   ls -la /app, cat package.json, ls node_modules, node -e "require('express')"

# Look inside a running container
docker exec -it <container> sh

# What changed in the container's filesystem compared to its image?
docker diff <container>

# Rebuild from scratch and show every step's full output
docker build --no-cache --progress=plain -t <image> .

# What does the image contain, layer by layer?
docker history <image>
```

### 5. "Works on my machine"

A classic trap with Node images: `COPY . .` copies **everything** in the folder, including a
local `node_modules` from running `npm install` on your Mac. The container may then work
on your machine and fail in CI, where there's no `node_modules`. Or it works for a pure-JavaScript
package and breaks for one with native code built for macOS. A `.dockerignore` and a clean
checkout prevent this. To reproduce what CI sees, make sure there's no local `node_modules`
when you build.

### 6. Health checks

A container being "Up" doesn't mean the app works. A `HEALTHCHECK` instruction lets Docker check
it regularly and show `(healthy)` or `(unhealthy)` in `docker ps`:

```dockerfile
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD <a command that exits 0 when the app is healthy>
```

The command runs **inside** the container, so it can only use tools the image has. `node:24-alpine`
has BusyBox `wget` but no `curl`, and `node` itself can make an HTTP request too.

### 7. `EXPOSE` doesn't do what many people think

`EXPOSE` only **documents** which port the app listens on. It doesn't open, publish or change
anything. What matters is the port the app actually listens on and the `-p host:container`
mapping in `docker run`. A wrong `EXPOSE` is misleading, but it doesn't break anything by itself.

---

## How to verify

```bash
docker build --no-cache -t fixed-app:latest .
docker run -d -p 3000:3000 --name my-app fixed-app:latest

docker ps                                           # "Up ... (healthy)" after a few seconds
docker inspect my-app --format '{{.State.Health.Status}}'   # healthy
curl -f http://localhost:3000                       # Hello from fixed container!
curl -f http://localhost:3000/health                # {"status":"healthy"}
docker logs my-app                                  # Server running on port 3000, nothing else
docker restart my-app && sleep 5 && curl -f http://localhost:3000   # survives a restart

docker rm -f my-app                                 # clean up
```

---

## My solution

### Debugging log

| # | Observation | Hypothesis | Test | Result |
|---|---|---|---|---|
| 1 | `docker build` stops at `RUN npm install`: `npm error enoent Could not read package.json: ... open '/app/package.json'` | `package.json` isn't in the image yet when `npm install` runs | read the Dockerfile order: `RUN npm install` comes **before** `COPY . .` | ✅ confirmed: `/app` is empty at that point |
| 2 | the challenge says the container *crashes on startup*, but here the build fails | older npm handled a missing `package.json` differently | built the broken Dockerfile with `node:14-alpine` (npm 6) | ✅ npm 6 only **warns** (`npm WARN saveError ENOENT ...`), the build succeeds, and the container exits with `Error: Cannot find module 'express'`, `Exited (1)`: the challenge's original symptom |
| 3 | comment: `# Wrong port exposed` above `EXPOSE 8080` | the app listens on a different port | `server.js` uses `PORT`, default `3000` | ✅ true, but **cosmetic**: `EXPOSE` only documents, it doesn't break anything |
| 4 | comment: `# Incorrect startup command` above `CMD ["node", "server.js"]` | the start command is wrong | `server.js` is in `/app` after `COPY`, and `npm start` runs the same command | ❌ **false**: the command was correct all along |
| 5 | the target expects `Up ... (healthy)` in `docker ps` | there's no health check | no `HEALTHCHECK` in the Dockerfile | ✅ confirmed: Docker can't report health without one |

### Root cause

**`npm install` ran before `package.json` was copied into the image.** The Dockerfile copied
the project (`COPY . .`) only *after* installing, so npm ran in an empty `/app` and installed
nothing.

How that shows up depends on the npm version:

| npm version | Symptom |
|---|---|
| npm 6 (`node:14`) | warnings only, build succeeds, container crashes on start: `Cannot find module 'express'`, exit code `1` |
| npm 11.21 (`node:24-alpine` today) | build fails: `npm error enoent Could not read package.json` |

The newer behavior is better: it fails early, loudly and at the right place. With npm 6, the
cause (a skipped install) and the symptom (a missing module at runtime) are two steps apart, which
makes it much harder to debug.

With old npm there's one more trap: `COPY . .` would also copy a **local `node_modules`** from a
developer's machine into the image. The container would then work locally and crash only in CI,
where there's no `node_modules`.

Two of the three comments in the broken Dockerfile were misleading: the port comment was right but
pointed at a harmless detail, and the startup command comment was simply wrong.

### Fix

[Dockerfile](Dockerfile):

| Change | Why |
|---|---|
| `COPY package.json package-lock.json ./` **before** installing | the actual fix: npm needs `package.json` to know what to install |
| `npm ci --omit=dev` instead of `npm install` | installs exactly what the lock file says, and fails loudly if the lock file is missing |
| `COPY server.js ./` **after** installing | a code change no longer reruns the install (Day 2) |
| explicit `COPY` of single files instead of `COPY . .` | no local `node_modules` can end up in the image |
| `ENV PORT=3000`, `EXPOSE 3000` | documents the port the app really listens on |
| `HEALTHCHECK` with BusyBox `wget` on `/health` | Docker reports `(healthy)` / `(unhealthy)`. `--start-interval=2s` gives a status within seconds after start |
| `USER node` | doesn't run as root |
| `node:24.23-alpine` instead of `node:24-alpine` | pinned to a minor version, so the base doesn't change without notice |
| `tini` as PID 1 (`ENTRYPOINT ["/sbin/tini", "--"]`) | passes `SIGTERM` on to node, so `docker stop` takes 0.5 s instead of 10 s (added after comparing with the reference solution, see below) |
| `CMD ["node", "server.js"]` **unchanged** | it was never broken |

### Verification

| Check | Result |
|---|---|
| Image builds | ✅ 172 MB, no warnings |
| Container starts and stays running | ✅ `Up` |
| Health check: `healthy` | ✅ `Up 2 seconds (healthy)`, status known 2.7 s after start |
| Health check detects a dead app | ✅ container without the server: `(unhealthy)` after 31 s, `wget: can't connect to remote host: Connection refused` |
| `curl /` and `/health` | ✅ `Hello from fixed container!` and `{"status":"healthy"}` |
| No errors in logs | ✅ only `Server running on port 3000` |
| Survives a restart | ✅ answers and is `healthy` again |
| Runs as | ✅ `node`, not root |
| Code change keeps the install cached | ✅ `npm ci` is `CACHED` after editing `server.js` |
| `docker stop` | ✅ 0.5 s, exit code `143` (stopped by `SIGTERM`). Before tini: 10.6 s, exit code `137` (killed) |

### Prevention

- **Dependency files first, then install, then code.** The standard Dockerfile order for every
  language (Day 1: `go.mod`, Day 2 and here: `package*.json`).
- **Use `npm ci` in images.** It refuses to run without a lock file and never silently installs
  nothing.
- **Copy explicitly, or use a `.dockerignore`.** Never let a local `node_modules` into an image.
- **Add a `HEALTHCHECK`** (or a readiness probe in Kubernetes), so "running" also means "working."
- **Treat build warnings seriously.** With npm 6, the only hint was a `WARN` line in a passing build.
- **Keep comments true, or delete them.** Outdated comments are worse than none: they send the
  next person in the wrong direction.

### Learnings

- **Find out first whether it fails at build time, at startup or while running.** Each phase has
  its own tools, and the fix is often in a different place than the symptom.
- **Tool versions change symptoms.** The same bug was a runtime crash with npm 6 and a build error
  with npm 11. A challenge (or a Stack Overflow answer) written for older versions can describe
  symptoms you'll never see.
- **Verify every claim, including comments.** One comment pointed at a harmless detail, another
  was wrong. Only the error message pointed at the real cause.
- **Test the failure case of a health check too.** A health check that never reports `unhealthy`
  is worse than none.
- **Test stopping, not only starting.** My first fix passed every check in the challenge's list,
  but each `docker stop` took 10 seconds and ended with a kill. Nothing in the checklist stopped
  the container.

### Comparison with the reference solution

The challenge page's fix matches mine on the core points: package files first,
`npm ci --omit=dev`, `EXPOSE 3000` and a `HEALTHCHECK`. One point was better in theirs, and I
adopted it.

**Signal handling (adopted).** Linux gives PID 1 no default handler for `SIGTERM`, and
`server.js` doesn't register one. So node as PID 1 ignores `docker stop`. Docker waits its
10-second grace period and then sends `SIGKILL`:

| Setup | PID 1 | `docker stop` takes | Exit code |
|---|---|---|---|
| my first fix | `node` | **10.6 s** | **137** (killed) |
| my first fix + `docker run --init` | `docker-init` | 0.5 s | 143 (stopped by `SIGTERM`) |
| reference solution (tini) | `tini` | 0.5 s | 143 |
| **my fix with tini** | `tini` | **0.5 s** | **143** |

A small init process as PID 1 passes signals on to node, and for a process that isn't PID 1,
`SIGTERM` stops it by default. I put tini into the image rather than relying on
`docker run --init`, because it then works everywhere, including Kubernetes, which has no
`--init` flag. The most thorough fix would be a `SIGTERM` handler in `server.js` that calls
`server.close()` and lets in-flight requests finish (graceful shutdown), but that changes the app,
which this challenge doesn't ask for.

**Where mine differs:**

| | Reference solution | Mine |
|---|---|---|
| Copying the code | `COPY . .` after `npm ci`, no `.dockerignore`: a local `node_modules` would **overwrite** the installed one, which is the "works on my machine" trap behind this challenge's root cause | only `COPY server.js ./` |
| Runs as | root | `node` |
| Base image | `node:24-alpine`, unpinned | `node:24.23-alpine` |
| `PORT` | recommended as `ENV PORT=3000` in the explanation, but not set in the Dockerfile. Port 3000 is hardcoded in the health check | `ENV PORT=3000`, used by the health check |
| Health check | defined twice with different commands: `node -e` in the Dockerfile, `wget --spider` in a compose file | once, in the Dockerfile |
| Debugging steps | start from a container that crashes at startup | start from today's symptom: the build fails |

One more detail: the reference's error table says exit code `137` means "Out of memory." It
means `SIGKILL`, which can come from the out-of-memory killer, but also from `docker stop` after
the grace period, exactly what my first fix did. `docker inspect` shows `OOMKilled: true` only in
the memory case.

---

## Resources

- [Docker: `docker logs`](https://docs.docker.com/reference/cli/docker/container/logs/)
- [Docker: `docker inspect`](https://docs.docker.com/reference/cli/docker/inspect/)
- [Docker: `docker events`](https://docs.docker.com/reference/cli/docker/system/events/)
- [Dockerfile reference: `HEALTHCHECK`](https://docs.docker.com/reference/dockerfile/#healthcheck)
- [Dockerfile reference: `EXPOSE`](https://docs.docker.com/reference/dockerfile/#expose)
