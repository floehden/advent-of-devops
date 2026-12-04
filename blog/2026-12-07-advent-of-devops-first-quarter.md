# Advent of DevOps 2026: What the First Seven Days Taught Me

*December 7, 2026 · Days 1–7 of 25 · [Code and notes for every day](../README.md) · [Also on Medium](https://medium.com/@florian.loehden/f8f5f9d06e4f?sharedUserId=florian.loehden)*

Advent calendars have a great property for learning: the portions are small. One challenge a day,
an hour or two of work, and the next door opens tomorrow whether you're "done" or not.
[Advent of DevOps](https://devops-daily.com/advent-of-devops) by DevOps Daily applies that to 25
hands-on DevOps tasks: containers, CI/CD, Infrastructure as Code, Kubernetes, observability and
security.

That makes it a great way to learn DevOps. The field is huge, and it's easy to get lost in a
200-page tutorial or a course you never finish. A daily challenge is small enough to fit next to a
normal workday, but real enough to teach you something you'd otherwise only learn in production.
And because every day builds a little on the last one, the small portions add up: a week in, I had
gone from a single Dockerfile to a tested, documented and released Terraform module.

Seven days in, a bit over a quarter of the way, it's time to look back. This post covers what each
day was about, what I measured, and the lessons that came up more than once.

## How I work through it

Every day gets its own folder in [the repository](../README.md) with a README: the challenge, the
concepts behind it, my solution, measured results, and a comparison with the reference solution
the challenge page reveals at the end.

That last part turned out to be the most valuable. The reference solutions are good, and they're a
second opinion: sometimes theirs was better and I adopted it, sometimes mine caught something
theirs missed. Either way, comparing forces you to understand *why* each line is there.

Even if you solve it with the assistance of AI, you can still learn a lot and get fascinating ideas
and insights. The interesting part isn't typing the Dockerfile. It's asking why the build got
slower, why a pipeline stayed green, or why a scanner disagrees with you.

## The first seven days at a glance

| Day | Challenge | Topic | Headline result |
|---|---|---|---|
| 1 | [Build a Minimal Docker Image](../day-01/) | Docker | 901 MB → **5.44 MB** (scratch) |
| 2 | [Fix the Slow Docker Build](../day-02/) | Docker | code-change rebuilds **~39% faster**, image 1.17 GB → 171 MB |
| 3 | [Add GitHub Actions CI](../day-03/) | CI/CD | Node 22/24/26 matrix, **15–20 s** per run |
| 4 | [Speed Up CI with Caching](../day-04/) | CI/CD | dependency step **80% faster**, 82% cache hit rate |
| 5 | [Debug a Broken Container](../day-05/) | Docker | root cause found; `docker stop` **10.6 s → 0.5 s** |
| 6 | [Write a Small Terraform Module](../day-06/) | IaC | secure-by-default S3 module, 14 offline tests |
| 7 | [Improve the Terraform Module](../day-07/) | IaC | 12 pre-commit hooks, 9 CI jobs, release v1.1.0 |

## Day by day

### Day 1: Build a minimal Docker image

A small Go web server, packed into the smallest image I could get. A multi-stage build did most of
the work: compile in a `golang` image, ship only the binary. The naive image was 901 MB, Alpine
14 MB, and `scratch` 5.44 MB, which is exactly the size of the stripped binary. At that point, the
base image is no longer the problem.

The surprise was on Apple Silicon: hardcoding `GOARCH=amd64` produces an image labeled `arm64`
that contains an x86 binary. Docker Desktop emulates it silently, so it works locally and fails on
a real arm64 host. `$BUILDPLATFORM` and `$TARGETARCH` solve that properly. The reference solution
had the same size but ran as root in `scratch`. A numeric `USER 10001:10001` works even without
`/etc/passwd`.

### Day 2: Fix the slow Docker build

A Node/TypeScript app rebuilt everything on every code change. The fix was mostly moving lines:
copy `package.json` and the lock file first, install, and only then copy the source. Rebuilds after
a code change went from about 4 s to 2.5 s.

The challenge targets 50%, and I got about 39%. The sample app has four dependencies, so
`npm install` was never the expensive part. In a real project with hundreds of packages it would be.
I also learned to check *both* stages: my first attempt fixed the build stage but broke the cache in
the final stage, and rebuilds got slower than before.

### Day 3: Add GitHub Actions CI

A test workflow for Node 22, 24 and 26. Two lessons stood out. First, GitHub only reads workflows
from the repository root, which matters in a repo with one folder per day. Second, and more
dangerous: `npm test | tee output.txt` exits with `tee`'s exit code. With the default shell, failing
tests left the build green. `shell: bash` adds `pipefail` and fixes it.

I only trusted the pipeline after pushing a deliberately failing test and watching all three jobs
turn red, with an annotation on the right line.

### Day 4: Speed up CI with caching

The common `cache: npm` one-liner caches downloads, but `npm ci` still runs every time. Caching
`node_modules` with an exact key (OS, Node version, lock file hash) and skipping the install on an
exact hit removed the step: 5 s → 1 s.

The bigger lesson was about measuring. GitHub runners vary by several seconds per step, more than
the optimization saves. Single runs ranged from 9 to 23 s. Only medians over many alternating runs
gave a stable answer: 32–39% faster per job, just short of the 40% target, for the same reason as on
Day 2.

### Day 5: Debug a broken container

A Dockerfile ran `npm install` before copying `package.json`. With npm 6, that meant warnings, a
successful build and a crash at startup. With today's npm 11, the build fails immediately. Same bug,
different symptom: a tutorial written for older versions can describe errors you'll never see.

My first fix passed every item on the challenge's checklist. The reference solution showed what the
checklist didn't test: stopping. Node as PID 1 ignores `SIGTERM`, so every `docker stop` waited
10 seconds and then killed the container (exit 137). With `tini` as PID 1, it stops in 0.5 s with
exit 143. I adopted it.

### Day 6: Write a small Terraform module

Day 6 switched to Infrastructure as Code: a reusable S3 bucket module where security is opt-out,
not opt-in. Two required inputs, and you get versioning, encryption, all public access blocks,
disabled ACLs and an HTTPS-only bucket policy. I used OpenTofu with a mocked AWS provider for unit
tests (14 tests, 8.6 s, offline) and LocalStack for real `apply` runs, with Moto as a cross-check.

The emulators were a lesson of their own. The current LocalStack image needs an account, so I pinned
the last free version. Moto ignored tags sent with `CreateBucket` and denied HTTPS requests under an
HTTPS-only policy. Neither emulator can prove the policy works; that needs real AWS. And a versioned
bucket isn't empty just because `aws s3 ls` shows nothing: old versions and delete markers make
`destroy` fail. Worse, a failed `destroy` had already removed the bucket's protections.

### Day 7: Improve the Terraform module

From "works" to "shareable": generated input/output docs with terraform-docs, TFLint, 12 pre-commit
hooks, a CHANGELOG, three new examples, and a CI pipeline that runs every check again. Each example
is applied against its own LocalStack container, not just validated. Pushing a tag now creates a
GitHub release with the matching CHANGELOG section.

Wiring the tools together showed where they disagree:

- **Checkov found a real gap.** Incomplete multipart uploads were only cleaned up if the caller wrote
  lifecycle rules. Every bucket now gets a built-in cleanup rule.
- **Then Checkov had a bug.** The same check kept failing. A minimal reproduction showed that
  Checkov drops a static block when a `dynamic` block of the same name sits next to it. The skip has
  that reason written next to it, and a test proves the rule is there.
- **A pinned version disappeared.** CI failed before scanning anything: the Trivy release I had
  pinned had been deleted from GitHub.
- **The terraform-docs GitHub Action ships an older terraform-docs** than I use locally, so CI
  installs the same CLI version instead.
- **Tag pushes ignore `paths:` filters.** The release tag also started two unrelated Day 4 workflows.

## What came up more than once

### 1. Measure, and be honest about the result

Day 2 and Day 4 both missed their targets, 39% instead of 50% and 32–39% instead of 40%. Both for
the same reason: the sample apps are tiny, so the step being optimized was never the slow part.
Writing that down is more useful than tuning the numbers. On Day 4, single runs would have
"proven" almost anything; medians over many runs didn't.

### 2. Prove that it can fail

A green pipeline that has never been red proves nothing. It came up again and again:

- a deliberately failing test (Day 3),
- a health check that has to report `unhealthy` (Day 5),
- `docker stop`, which the checklist never tested (Day 5),
- a drift test on the bucket (Day 6),
- a planted bad variable that the hooks must reject (Day 7).

### 3. Versions change everything

Most of the surprises were version surprises:

- npm 6 vs. 11 turned a runtime crash into a build error (Day 5).
- The challenge pages use Node 18, which reached end of life in April 2025, and older action versions.
- LocalStack's newer images need an auth token (Day 6).
- TFLint moved out of Homebrew's main repository (Day 7).
- A pinned Trivy release was deleted (Day 7).
- The terraform-docs action lags behind the CLI (Day 7).

Pin versions, but expect pins to break too.

### 4. Defaults are the real security

- Non-root containers (Days 1, 2, 5).
- An S3 module that is private, encrypted and HTTPS-only with only the required inputs (Day 6).
- A cleanup rule that every bucket gets without asking (Day 7).

People rarely change defaults, so the defaults are what actually runs in production.

### 5. Reference solutions are a map, not the territory

The reference solutions were consistently a good starting point, and comparing against them was
worth it every day. They also contained traps:

- a `scratch` image running as root (Day 1),
- a `chown -R` that duplicates `node_modules` into a new layer on every build (Day 2),
- exit code 137 explained as "out of memory", although it means `SIGKILL` (Day 5),
- access logging via an ACL that the module's own settings disable (Day 7),
- a security scan with `soft_fail: true`, which reports findings but never fails the build (Day 7).

### 6. Emulators are great, until they aren't

Mocked providers and LocalStack made it possible to test infrastructure code without an AWS account,
without cost and without cleanup risk. CI applies all five Day 7 examples in about two minutes. But
LocalStack doesn't enforce bucket policies or deliver access logs, and Moto gets some details wrong.
Know which claims your emulator can actually check.

## Why small portions work

Looking back at the first week, the format did more than the individual topics. One focused problem
a day leaves time to dig into the "why" instead of rushing to the next chapter: why the build got
slower, why the pipeline stayed green, why the scanner disagreed. Those detours were where most of
the learning happened. And a small portion is easy to start, which is what keeps you going on a busy
day. If you've been meaning to learn DevOps, or to fill the gaps between the parts you already know,
a calendar like this is a low-pressure way to do it.

## What's next

The next quarter moves to Kubernetes:

- deploying the app (Day 8),
- fixing a failing pod (Day 9),
- wrapping it in a Helm chart (Day 10),

and then observability with Prometheus and Grafana. The containers finally get somewhere to run.

If you want to follow along, everything is in
[the repository](https://github.com/floehden/advent-of-devops): one folder per day, with the
challenge, the concepts, my solution, the measurements and the comparison with the reference. And if
you're doing Advent of DevOps yourself, I'd love to hear what surprised you.

---

*This post was written with AI assistance.*
