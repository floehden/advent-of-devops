# Day 02 – Fix the Slow Docker Build

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-2>
> **Difficulty:** Beginner · **Topic:** Docker · **Focus:** layer caching, build optimization

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Day 1 was about the **size** of the image you ship. Day 2 is about the **time** it takes to build
it. That matters most during development: when every code change triggers a full rebuild, the
feedback loop gets slow and people stop building images locally. In CI, slow builds cost runner
minutes on every push.

The trick is to **make Docker's layer cache work for you**, so a code change only rebuilds what
actually depends on the code.

## Today's Challenge

### Scenario

You've inherited a Dockerfile from a previous developer, and it's painfully slow. Every code
change triggers a full rebuild that takes several minutes. Your team is frustrated with the slow
feedback loop during development.

### Task

Rewrite the Dockerfile so the build time is reduced by at least 50%.

### Requirements

- [ ] Maintain the same functionality
- [ ] Reduce build time by at least 50%
- [ ] Optimize layer caching
- [ ] Follow Docker best practices

### Targets

| Metric | Target |
|---|---|
| Build time reduction | 50% or more |
| Cache hit rate | maximize layer reuse |
| First build | may be similar, but **rebuilds** should be fast |

### Sample app

A small TypeScript + Express server, compiled with `tsc`:

| File | Content |
|---|---|
| [Dockerfile.slow](Dockerfile.slow) | the inherited slow Dockerfile (from the challenge, unchanged) |
| [package.json](package.json) | from the challenge, unchanged |
| [package-lock.json](package-lock.json) | generated with `npm install --package-lock-only` (needed for `npm ci`) |
| [tsconfig.json](tsconfig.json) | not on the challenge page, minimal config: `src/` → `dist/` |
| [src/index.ts](src/index.ts) | not on the challenge page, minimal app: `GET /` and `GET /health` on port 3000 |

The slow Dockerfile:

```dockerfile
FROM node:24

# Install everything first (breaks cache on any file change)
WORKDIR /app
COPY . .

# Install dependencies (runs every time anything changes)
RUN npm install

# Build the application
RUN npm run build

# Install production dependencies
RUN npm prune --omit=dev

EXPOSE 3000

CMD ["node", "dist/index.js"]
```

---

## Key concepts

### 1. How the layer cache works

Each instruction in a Dockerfile creates a **layer**. When you build again, Docker goes through
the instructions top to bottom and reuses a cached layer as long as nothing it depends on has
changed:

- for `RUN`, the instruction text and the layer before it must be unchanged,
- for `COPY`/`ADD`, the **content of the copied files** must also be unchanged.

The important rule: **as soon as one layer is rebuilt, every layer after it is rebuilt too.**
So the order of instructions decides how much work a change causes.

### 2. What's wrong with the slow Dockerfile

```
COPY . .            ← any file changes (even README.md) → cache miss here
RUN npm install     ← so this always runs again: downloads all packages
RUN npm run build   ← runs again (needed, the code changed)
RUN npm prune       ← runs again
```

`COPY . .` comes first, so editing a single line of code invalidates the expensive
`npm install` layer. Dependencies change rarely and code changes all the time, but this order
treats them the same.

### 3. Order from least to most frequently changing

Copy the files that describe dependencies **first**, install, and only then copy the code:

```
COPY package.json package-lock.json   ← changes rarely
RUN npm ci                            ← cached as long as dependencies don't change
COPY src, tsconfig.json               ← changes often
RUN npm run build                     ← only this reruns on a code change
```

The same pattern works for every ecosystem: `go.mod`/`go.sum` + `go mod download` (like on
Day 1), `requirements.txt` + `pip install`, `pom.xml` + `mvn dependency:go-offline`, and so on.

### 4. `npm ci` instead of `npm install`

| | `npm install` | `npm ci` |
|---|---|---|
| Input | `package.json`, may update the lock file | **exactly** what `package-lock.json` says |
| Reproducible | no, versions can drift between builds | yes |
| Existing `node_modules` | reused and modified | deleted first |
| Meant for | development | CI and Docker builds |

### 5. `.dockerignore`

The slow build sends **everything** in the folder to Docker as the build context: a local
`node_modules`, `dist`, `.git`, editor files, maybe even a `.env` with secrets. A `.dockerignore`
keeps the context small, stops unrelated files from busting the cache, and keeps secrets out of
the image. It also prevents a local `node_modules` built for macOS from ending up in a Linux image.

### 6. Multi-stage build

Building needs the dev dependencies (`typescript`, `@types/*`). Running the app only needs
`express` and the compiled `dist/`. A builder stage compiles the code, and the final stage only
gets production dependencies plus `dist/`, like the Go binary on Day 1. That replaces the
`npm prune` step and makes the final image much smaller.

### 7. Going further: BuildKit cache mounts

Even when the dependency layer has to be rebuilt (a new package), npm doesn't have to download
everything again. A cache mount keeps npm's download cache between builds without putting it
into the image:

```dockerfile
# syntax=docker/dockerfile:1
RUN --mount=type=cache,target=/root/.npm npm ci
```

---

## Baseline: the slow Dockerfile

Measured on an M-series Mac (Docker 28.5, `linux/arm64`), with the `node:24` base image already
pulled, so download time for the base isn't counted:

| Scenario | Time |
|---|---|
| Cold build (`--no-cache`) | 5.5 s |
| Rebuild, nothing changed | 0.9 s |
| Rebuild after a one-line code change | 4.2–4.4 s, a **full rebuild** |

| | |
|---|---|
| Image size | **1.17 GB** (the `node:24` base alone is 1.14 GB) |
| Runs as | **root** |

The app is tiny, so the absolute times are small. In a real project with hundreds of packages
`npm install` takes minutes, but the pattern is the same: a code change costs as much as a cold
build.

## How to verify

```bash
# 1. Cold build (no cache)
time docker build --no-cache -t advent-day2:v1 .

# 2. Rebuild after a small code change (should be much faster)
echo "// change" >> src/index.ts
time docker build -t advent-day2:v2 .
git checkout src/index.ts          # undo the change

# 3. Which steps came from the cache?
docker build -t advent-day2:v3 . --progress=plain 2>&1 | grep -E "CACHED|DONE"

# 4. Still works?
docker run --rm -d -p 3000:3000 --name day2 advent-day2:v3
curl http://localhost:3000          # → Hello from Advent of DevOps Day 2!
curl http://localhost:3000/health   # → {"status":"ok"}
docker stop day2

# Compare against the slow version
time docker build --no-cache -f Dockerfile.slow -t advent-day2:slow .
```

---

## My solution

[Dockerfile](Dockerfile) and [.dockerignore](.dockerignore):

- **Order from rare to frequent changes:** `package.json` + `package-lock.json` → `npm ci` →
  `tsconfig.json` + `src/` → `npm run build`. A code change only reruns the last two steps.
- **Multi-stage:** the build stage installs all dependencies and compiles. The final stage on
  `node:24-alpine` installs only production dependencies (`npm ci --omit=dev`) and copies `dist/`
  **last**, so the production install stays cached on code changes too.
- **`npm ci`** with the lock file instead of `npm install`: reproducible and made for builds.
- **BuildKit cache mount** for `/root/.npm`: when dependencies do change, packages come from the
  local cache instead of the network.
- **Allowlist `.dockerignore`** (`*` plus `!src`, `!package*.json`, `!tsconfig.json`): the build
  context contains only what the build needs.
- **`--platform=$BUILDPLATFORM`** on the build stage: compiling runs natively, since `tsc` output is
  platform-independent JavaScript.
- **`USER node`**: runs as the unprivileged user that ships with the image.

### Results

Both Dockerfiles measured under the same conditions (M-series Mac, Docker 28.5); code change =
one appended line in `src/index.ts`, dependency change = an edited `package.json`:

| Scenario | Slow | Optimized | Improvement |
|---|---|---|---|
| Cold build (`--no-cache`) | 4.3 s | 6.9 s | slower (two installs, one per stage) |
| **Code change rebuild** | 4.0–4.1 s | **2.5–2.6 s** | **~39% faster** |
| Dependency change rebuild | 3.9 s | 4.1 s | about the same |
| **Image size** | 1.17 GB | **171 MB** | **~85% smaller** |
| Runs as | root | `node` | ✅ |

On a code change, both install steps now come from the cache. What's left is `tsc` (about 1.2 s)
and Docker's fixed overhead per build (about 1 s). I also tried skipping type-checking with
`tsc --noCheck`: no measurable difference, so there's nothing left to optimize in the Dockerfile.

**About the 50% target:** this sample app has only 4 packages, so `npm install` was never the
expensive part. In the slow version it costs around 1.5 s per build. In a real project with
hundreds of packages, the install step takes minutes and dominates the build. There, the same
reordering removes it from every code-change rebuild, which is where the 80–90% improvement on
the challenge page comes from.

### Learnings

- **Layer order is everything.** The fix is mostly *moving lines around*: no new tools, no
  new base image.
- **Check both stages.** My first attempt fixed the build stage but copied `dist/` *before* the
  production install in the final stage, so that install still ran on every code change.
  Rebuilds got *slower* than the original.
- **`npm ci` needs the lock file in the context.** An allowlist `.dockerignore` that only lets
  `package.json` through silently forces `npm install` to resolve versions fresh on every build.
- **Dev dependencies belong in the build stage.** `npm ci --omit=dev` there means no `tsc`.
- **Measure, don't assume.** With a tiny app, Docker's fixed overhead per build dominates and the
  gain looks smaller than expected. A multi-stage build can even make the *cold* build slower.
  What counts is the build you run many times a day: the rebuild after a code change.
- **Faster and smaller go together:** the multi-stage build that keeps the cache effective also
  cuts the image from 1.17 GB to 171 MB.

### Comparison with the reference solution

The challenge page's solution uses the same layer order, so code-change rebuilds are just as fast.
I built it next to mine under the same conditions:

| | Reference solution | Mine |
|---|---|---|
| Code change rebuild | 2.6–2.7 s | 2.4–2.5 s |
| Image size | 174 MB | 171 MB |
| Runs as | `appuser` (UID 1001, created in the Dockerfile) | `node` (UID 1000, ships with the image) |
| npm cache mount | no, re-downloads on every dependency change | yes |
| `--platform=$BUILDPLATFORM` | no, `tsc` runs under emulation when cross-building | yes |
| `.dockerignore` | denylist (exclude known files) | allowlist (include only what's needed) |

Where they differ:

- **`chown -R appuser:appgroup /app` is a trap.** It runs after `COPY --from=builder /app/dist`,
  so it **reruns on every code change**. Changing a file's owner also rewrites the file into a new
  layer, so it **duplicates all of `node_modules`**. That's the extra 2.41 MB layer here, and in a
  real project it would be hundreds of MB, rewritten on every build. It's also less secure: the app
  user then owns its own code and dependencies and could modify them. The process only needs read
  access, so root ownership plus `USER node` is better.
- **A denylist misses what nobody thought of.** It excludes `.env` and `.env.local`, but a
  `.env.production` would still land in the build context. An allowlist only lets in what's named.

About the page's explanation: its list of problems matches mine. Its timing table (120 s → 15 s,
87% faster) is illustrative, for a larger hypothetical project, and doesn't come from measurement
commands on the page. Its claim that the first build gets 17% faster also doesn't match what I
measured. A multi-stage build installs dependencies twice, so the cold build is the same or slower.

### Would a "parallel" multi-stage build help?

The challenge page suggests, as an advanced idea, splitting the build into more stages so they
run in parallel:

```dockerfile
FROM base AS dependencies
RUN npm ci

FROM base AS test
COPY --from=dependencies /app/node_modules ./node_modules
RUN npm test

FROM base AS build
COPY --from=dependencies /app/node_modules ./node_modules
RUN npm run build
```

**For this project: no.**

- **BuildKit already parallelizes my Dockerfile.** It runs independent steps at the same time.
  In a cold build, the production install (`npm ci --omit=dev`) and the full install (`npm ci`)
  start together, because the final stage only needs the build stage at the last
  `COPY --from=build`. BuildKit also runs the identical first steps of both stages
  (`FROM`, `WORKDIR`, `COPY package*.json`) only once.
- **Rebuilds have nothing left to parallelize.** On a code change, both installs come from the
  cache. What remains is `COPY src` → `tsc` → `COPY dist`, and each step needs the one before it.
  More stages only add `COPY --from` steps that move `node_modules` around.
- **The snippet doesn't work as shown:**
  - `base` is never defined. It needs `FROM node:24-alpine AS base` with `WORKDIR` and
    `COPY package*.json` first.
  - The `test` stage never runs in a normal build. BuildKit skips stages the final stage doesn't
    depend on, so tests only run with `docker build --target test`. It's easy to believe tests run
    on every build when they silently don't.
  - `package.json` has no `test` script, so `npm test` would fail.

**When it does help:** with several slow, independent steps (tests, linting and the build at the
same time in CI), with builds that produce several outputs (frontend and backend from one
Dockerfile), or with `--target` to build a `test` image and a slim production image from the same
file. A `test` stage built with `--target test` could be useful for Day 3 (GitHub Actions CI).

---

## Resources

- [Docker: Build cache](https://docs.docker.com/build/cache/)
- [Docker: Multi-stage builds](https://docs.docker.com/build/building/multi-stage/)
- [Docker: .dockerignore files](https://docs.docker.com/build/concepts/context/#dockerignore-files)
- [Docker: BuildKit](https://docs.docker.com/build/buildkit/)
- [npm ci](https://docs.npmjs.com/cli/commands/npm-ci/)
