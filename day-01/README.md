# Day 01 – Build a Minimal Docker Image

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-1>
> **Difficulty:** Beginner · **Topic:** Docker · **Tags:** Containerization, Optimization, Alpine, Go

---

## About Advent of DevOps

[Advent of DevOps](https://devops-daily.com/advent-of-devops) by DevOps Daily is an advent calendar
of hands-on DevOps challenges, inspired by *Advent of Code*. It runs from **December 1 to 25, 2026**:
one small, practical task per day.

### How it works

1. **Pick a day.** Start at Day 1 or jump to any day; each challenge stands on its own.
2. **Read the challenge.** Every day has the same structure: a short real-world *scenario*
   ("your manager is worried about…"), a concrete *task* with *requirements*, measurable *targets*,
   and usually a *sample app* to work with.
3. **Solve it yourself.** The page includes a hidden reference solution with an explanation.
   Try it on your own first, then compare.
4. **Verify.** Check your result against the targets (size, speed, security, …).
5. **Share (optional).** Mark the day as complete on the site, and share your solution on X
   (tag `@thedevopsdaily`) or LinkedIn (`#AdventOfDevOps`).

There is no automated grader. You check your own work against the targets. If you finish all
challenges you get a certificate, and finishers can enter a giveaway (entries close on December 31).

### The overall goal

Over the 25 days you work through the core DevOps toolchain, from a single container to a full
delivery and operations setup:

| Area | Days |
|---|---|
| Docker and containers | 1, 2, 5, 23 |
| CI/CD (GitHub Actions) | 3, 4 |
| Infrastructure as Code (Terraform) | 6, 7 |
| Kubernetes and Helm | 8, 9, 10, 14, 16, 22 |
| Observability (Prometheus/Grafana, logs) | 11, 12 |
| Security (scanning, secrets, hardening) | 13, 20, 24 |
| Automation, Serverless, Cloud, Performance | 15, 17, 18, 19, 21 |
| Reflection | 25 |

Many challenges build on each other. The container you build today is the kind of artifact that
later days put into CI pipelines, scan for vulnerabilities, and deploy to Kubernetes. A small,
clean image now makes all of those later steps easier.

---

## Today's Challenge

### Scenario

You're tasked with containerizing a small application, but your manager is concerned about image
size and security. Large images slow down deployments, cost more to store, and have larger attack
surfaces. Your goal is to create the smallest, most efficient Docker image possible.

### Task

Create the smallest working Docker image you can for a tiny Go application.

### Requirements

- [ ] Image must be **under 25 MB**
- [ ] Application must run successfully
- [ ] Use **multi-stage builds**
- [ ] Use **Alpine Linux** base images or **scratch**
- [ ] Compile the Go binary **statically** for a minimal final image

### Targets

| Metric | Target |
|---|---|
| Image size | under 25 MB (under 10 MB is possible with `scratch`) |
| Startup time | under 1 second |
| Security | minimal attack surface with an Alpine/scratch base |

### Sample app

The app is in [main.go](main.go): a tiny HTTP server on port `8000` that answers every request
with `Hello from Advent of DevOps!`. A [go.mod](go.mod) is included so the module builds with
current Go versions.

```go
package main

import (
	"fmt"
	"net/http"
)

func main() {
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain")
		w.WriteHeader(http.StatusOK)
		fmt.Fprint(w, "Hello from Advent of DevOps!")
	})

	fmt.Println("Server running on port 8000...")
	if err := http.ListenAndServe(":8000", nil); err != nil {
		fmt.Printf("Error starting server: %v\n", err)
	}
}
```

---

## Why this matters

A naive Dockerfile (`FROM golang`, copy the code, `go run`) gives you an image of roughly
**800 MB**. It ships the whole Go toolchain, a full Debian userland, a shell, a package manager,
and hundreds of libraries. The app needs none of that at runtime. Every extra megabyte:

- **slows down** pulls and deployments, especially when scaling out or on cold nodes,
- **costs** registry storage and network transfer,
- **widens the attack surface**: every binary and library in the image is something that can have
  a CVE, and a shell or package manager is a gift to an attacker who gets in.

The idea: **the runtime image should contain your app and nothing else it doesn't need.**

## Key concepts

### 1. Multi-stage builds

A Dockerfile can have several `FROM` instructions. Each one starts a new *stage*. You compile in
a heavy **builder** stage that has the Go toolchain, then copy **only the finished binary** into
a tiny **final** stage. Everything in the builder stage is thrown away and never ends up in the
image you ship.

```
┌─────────────────────────┐        COPY --from=builder        ┌──────────────────────┐
│ Stage 1: builder        │  ───────── only the binary ─────▶ │ Stage 2: final       │
│ golang:<ver>-alpine     │                                   │ alpine or scratch    │
│ toolchain, sources, ... │                                   │ just the binary      │
└─────────────────────────┘                                   └──────────────────────┘
        (discarded)                                                 (shipped)
```

### 2. Static compilation

By default Go may link some parts (for example DNS resolution in `net`) dynamically against the C
library via **cgo**. A dynamically linked binary needs that library at runtime, so it won't start
in an empty image.

Setting `CGO_ENABLED=0` makes Go use its pure-Go implementations and produce a **fully static
binary** with zero runtime dependencies. Combined with `GOOS=linux` (and the right `GOARCH`), you
get one self-contained executable that runs on any Linux kernel, even in an empty filesystem.

Useful build flags:

| Flag | Effect |
|---|---|
| `CGO_ENABLED=0` | no cgo, so a static binary |
| `GOOS=linux` | build for Linux, even when building on macOS |
| `-ldflags="-s -w"` | strip the symbol table and DWARF debug info: a noticeably smaller binary |
| `-trimpath` | remove local file system paths from the binary (reproducibility, less info leaked) |

### 3. Choosing the final base image

| Base | Approx. size | Contains | Trade-off |
|---|---|---|---|
| `golang:<ver>` | ~800 MB | full toolchain + Debian | never ship this |
| `golang:<ver>-alpine` | ~300 MB | toolchain + Alpine | good **builder**, still too big to ship |
| `alpine` + binary | ~15 MB | musl, BusyBox shell, `apk` | easy to debug (`docker exec … sh`), can add a non-root user |
| `scratch` + binary | ~7 MB | **nothing** but your binary | smallest, least attack surface; no shell, no CA certs, no `/etc/passwd` |

With `scratch` you have to bring anything the app needs yourself. Typical examples are CA
certificates (for outgoing HTTPS), timezone data, or a non-root user entry. The sample app
needs none of these, which makes it a perfect `scratch` candidate.

### 4. Security extras

- **Run as non-root:** create a user (Alpine) or set a numeric `USER 10001` (scratch), so a
  compromised process doesn't run as root inside the container.
- **Pin versions:** use explicit image tags (or digests) instead of `latest` for reproducible builds.
- **`.dockerignore`:** keep the build context small and avoid accidentally copying secrets or
  `.git` into the builder.

---

## How to verify

```bash
# Build (Alpine and/or scratch variant)
docker build -t advent-day1:alpine  -f Dockerfile .
docker build -t advent-day1:scratch -f Dockerfile.scratch .

# 1. Size: must be < 25 MB
docker images advent-day1

# 2. It runs and answers
docker run --rm -d -p 8000:8000 --name day1 advent-day1:scratch
curl http://localhost:8000          # → Hello from Advent of DevOps!
docker logs day1                    # → Server running on port 8000...
docker stop day1

# 3. Startup time: < 1 second
time (docker run --rm -d -p 8000:8000 --name day1 advent-day1:scratch \
      && until curl -s localhost:8000 >/dev/null; do sleep 0.05; done)
docker stop day1

# 4. Non-root (Alpine variant)
docker run --rm advent-day1:alpine whoami   # → should NOT be root

# 5. What's inside? Inspect the layers
docker history advent-day1:alpine
docker history advent-day1:scratch
```

> **Apple Silicon note:** `docker build` produces an `arm64` image by default on an M-series Mac.
> To build for x86 servers, add `--platform linux/amd64`.

---

## My solution

Two variants of the same multi-stage build. They differ only in the final stage:

| File | Final stage | Build |
|---|---|---|
| [Dockerfile](Dockerfile) | `alpine:3.22` + non-root user `app` | `docker build -t advent-day1:alpine .` |
| [Dockerfile.scratch](Dockerfile.scratch) | `scratch` + `USER 10001:10001` | `docker build -f Dockerfile.scratch -t advent-day1:scratch .` |

Both share the same builder stage:

- `FROM --platform=$BUILDPLATFORM` with `ARG TARGETOS TARGETARCH`: the compiler runs natively on
  the build machine and cross-compiles for whatever `--platform` you ask for. That's fast on an
  M-series Mac, and `--platform linux/amd64` still gives a correct x86 image.
- `CGO_ENABLED=0` plus `-trimpath -ldflags="-s -w"`: a fully static, stripped binary.
- `COPY go.mod` → `go mod download` → `COPY *.go`: the dependency layer stays cached while only
  code changes. The [.dockerignore](.dockerignore) keeps everything else out of the build context.
- `ENTRYPOINT` instead of `CMD`, so arguments passed to `docker run` reach the app.

### Results

Measured on an M-series Mac (Docker 28.5, `linux/arm64`):

| Variant | Image size | Startup¹ | Runs as | Layers | Shell inside |
|---|---|---|---|---|---|
| Naive `golang:1.27` (baseline) | 901 MB | – | root | many | yes |
| **Alpine** | **14 MB** | 0.61 s | `app` (UID 10001) | 3 | yes (BusyBox) |
| **scratch** | **5.44 MB** | 0.59 s | UID 10001 | 1 | no |
| scratch, `--platform linux/amd64` | 5.84 MB | – | UID 10001 | 1 | no |

¹ Time from `docker run` until the first successful `curl`, so it includes container creation.

Both variants meet all targets: under 25 MB, under 1 s startup, multi-stage build, static
binary, Alpine/scratch base. The scratch image also beats the 10 MB stretch goal.

Where the bytes go:

| Component | Size |
|---|---|
| Go binary, static, not stripped | 8.0 MB |
| Go binary, static, `-s -w` stripped | 5.44 MB |
| `alpine:3.22` base | 8.54 MB |

So the scratch image **is** the binary: 5.44 MB image = 5.44 MB binary. The Alpine variant is the
same binary plus about 8.5 MB of Alpine userland.

### Learnings

- **Multi-stage builds deliver the biggest win:** 901 MB → 14 MB just by not shipping the toolchain.
- **Stripping (`-s -w`) cuts about a third** of the binary (8.0 → 5.44 MB) without changing behaviour.
  You lose symbols for debuggers, but stack traces in panics still work.
- **Once you're on scratch, the base image is no longer the problem.** The remaining size is the Go
  runtime and the `net/http` package.
- **scratch vs Alpine is a trade-off, not a clear winner.** scratch is smaller and has nothing an
  attacker could use (no shell, no package manager). Alpine lets you `docker exec -it … sh` to debug,
  and you can `apk add` CA certificates or timezone data. For this app scratch is the better choice.
  An app that makes outgoing HTTPS calls would need CA certificates copied into scratch.
- **Hardcoding `GOARCH=amd64` is a trap on Apple Silicon.** The image gets labelled `arm64` but
  contains an x86 binary. Docker Desktop silently emulates it, so it seems to work locally and then
  fails on a real arm64 host. `$BUILDPLATFORM`/`$TARGETARCH` solves this properly.
- **Non-root works even in scratch.** A numeric `USER 10001:10001` needs no `/etc/passwd`.

### Comparison with the reference solution

The challenge page has its own Alpine and scratch Dockerfiles. I built both, and they come out at
the same size as mine: **5.44 MB** on scratch and **13.9 MB** on Alpine (mine: 14 MB). Both work.
The differences are in security, portability and a few outdated flags:

| | Reference solution | Mine |
|---|---|---|
| scratch runs as | **root** (no `USER`) | UID 10001 |
| Alpine base | `alpine:latest` | `alpine:3.22` (pinned) |
| Cross-platform builds | builder runs on the target platform, so `--platform linux/amd64` compiles under emulation on an M-series Mac (correct, but slow) | builder runs natively and cross-compiles with `$TARGETARCH` |
| Build cache | `-a` rebuilds every package each time | Go's build cache stays usable |
| Dependencies | `COPY main.go` only (fine here, but no `go.mod`) | `go.mod` layer first, then `*.go` |
| Paths in the binary | local build paths are baked in | removed with `-trimpath` |
| Start command | `CMD` | `ENTRYPOINT` |

Three of the reference flags have no effect here:

- **`-installsuffix cgo`** is a workaround from before Go 1.10. Since then the build cache keeps
  cgo and non-cgo builds apart on its own.
- **`-extldflags "-static"`** passes options to the external C linker. With `CGO_ENABLED=0`, Go uses
  its own internal linker, so the flag is ignored. Both reference builds produce exactly the same
  5.44 MB binary.
- **`-a`** forces all packages to rebuild. Same result, just slower builds.

These flags are common in older blog posts. `CGO_ENABLED=0` plus `-ldflags '-s -w'` already does
everything that matters.

The reference Alpine version also uses `COPY --chown=appuser:appgroup`. That isn't needed: the
user only has to execute the binary, not change it. Leaving root as the owner is slightly safer,
since the process can't overwrite its own executable.

### Python and Node alternatives

The challenge page has an optional bonus with the same server in Python (`http.server`) and Node
(`http` module), both using only built-in libraries. Their Dockerfiles are a single stage:
`FROM python:3.12-alpine` or `FROM node:24-alpine`, add a non-root user, copy the script, run it.

They can't meet the 25 MB target, and a multi-stage build barely helps. Go compiles the app and
its runtime into one static binary, so the image can be just that binary. Python and Node ship
source code, so the image must also contain the interpreter, its standard library and libc.

I built both in [bonus/](bonus/):

| File | Base | Build |
|---|---|---|
| [bonus/python/Dockerfile](bonus/python/Dockerfile) ([app.py](bonus/python/app.py)) | `python:3.12-alpine`, user `app` | `docker build -t advent-day1:python bonus/python` |
| [bonus/node/Dockerfile](bonus/node/Dockerfile) ([app.js](bonus/node/app.js)) | `node:24-alpine`, built-in user `node` | `docker build -t advent-day1:node bonus/node` |

Measured the same way as the Go results above (startup as the median of 3 runs; memory is the
idle container's usage from `docker stats`):

| Variant | Image size | Startup | Memory (idle) | Meets 25 MB? |
|---|---|---|---|---|
| Go on `scratch` | **5.44 MB** | 0.52 s | 2.3 MiB | ✅ |
| Go on Alpine | **14 MB** | 0.51 s | 2.1 MiB | ✅ |
| Python on Alpine | **53.2 MB** | 0.68 s | 12.1 MiB | ❌ |
| Node on Alpine | **167 MB** | 0.55 s | 11.7 MiB | ❌ |

All four answer `Hello from Advent of DevOps!` and run as non-root. The app code adds only a few
hundred bytes, so the Python and Node images are essentially their base images.

The page estimates about 70 MB for Node. That's probably the compressed download size, while
`docker images` shows the unpacked size on disk.

Startup is roughly the same for all four: most of the half second is Docker creating the
container, not the app. The real differences are size (10× to 30×) and memory (about 5×).

**Takeaway:** the choice of language and runtime decides the image size more than any Dockerfile
trick. Distroless base images or bundling the app into a standalone binary can shrink Python and
Node images, but not close to a static Go binary on `scratch`.

---

## Resources

- [Docker: Multi-stage builds](https://docs.docker.com/build/building/multi-stage/)
- [Docker: Building best practices](https://docs.docker.com/build/building/best-practices/)
- [Docker: Create a minimal base image using scratch](https://docs.docker.com/build/building/base-images/#create-a-minimal-base-image-using-scratch)
- [Docker Hub: alpine](https://hub.docker.com/_/alpine)
- [Docker Hub: golang](https://hub.docker.com/_/golang)
