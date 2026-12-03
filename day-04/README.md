# Day 04 – Speed Up CI with Caching

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-4>
> **Difficulty:** Intermediate · **Topic:** CI/CD

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Day 3 set up CI. Day 4 makes it fast. Every CI run starts on a fresh, empty machine, so without
caching it downloads and installs the same dependencies again and again. **Caching** keeps
files between runs so the next run can skip that work.

It's the CI counterpart of Day 2: there, Docker's layer cache made image builds fast. Here,
GitHub's cache does the same for workflow runs. The idea is the same in both: **don't redo work
whose inputs haven't changed.**

## Today's Challenge

### Scenario

Your GitHub Actions workflow runs every time, but it's downloading and installing the same
dependencies repeatedly. Each run takes 5+ minutes when it could take less than 2 minutes with
proper caching.

### Task

Add caching for dependencies to your GitHub Actions workflow.
**Goal:** achieve 40% faster run times through intelligent caching.

### Targets

| Metric | Target |
|---|---|
| Time reduction | 40% or more |
| Cache hit rate | 80%+ on subsequent runs |
| Cache size | reasonable (under 500 MB) |

### Sample app

The challenge page only gives the slow workflow, which runs `npm install`, `npm test` and
`npm run build`. It doesn't include an app, so I wrote one with a typical Node setup and enough
dependencies (419 packages) for caching to matter:

| File | Content |
|---|---|
| [src/app.ts](src/app.ts) | Express 5 app: `GET /`, `GET /add/:a/:b`, `GET /health`, plus `add` and `multiply` |
| [src/server.ts](src/server.ts) | starts the server on port 3000 |
| [tests/app.test.ts](tests/app.test.ts) | 6 Jest tests, including HTTP tests with `supertest` |
| [package.json](package.json) | Express, TypeScript, Jest + `ts-jest`, `supertest`, type definitions |
| [package-lock.json](package-lock.json) | generated, 419 packages |
| [tsconfig.json](tsconfig.json), [jest.config.js](jest.config.js) | `src/` → `dist/`; Jest runs TypeScript tests through `ts-jest` |

The slow workflow is at the repo root:
[.github/workflows/day-04-slow-ci.yml](../.github/workflows/day-04-slow-ci.yml). It's unchanged
from the challenge except for what this repo needs: a `paths:` filter and
`working-directory: day-04` (see [Day 03](../day-03/README.md), "Workflows only work from the repo root"),
and `workflow_dispatch` so it can be rerun by hand for timing comparisons.

> **Version note:** TypeScript 7 is out, but `ts-jest` only supports TypeScript below 7, so this
> app stays on TypeScript 5.9.

Run it locally:

```bash
cd day-04
npm ci
npm test        # 6 tests
npm run build   # → dist/
```

---

## Key concepts

### 1. How the GitHub Actions cache works

```
job starts ──▶ restore: look up the cache by key ──▶ ... steps ... ──▶ job ends: save under key
                 exact match?   → cache-hit = true                         (only if the key was a miss)
                 prefix match?  → restore-keys fallback, cache-hit = false
                 nothing?       → start empty
```

- **Key:** the cache's name. Usually built from things that change exactly when the cached
  content should change, for example `${{ runner.os }}-node-${{ hashFiles('day-04/package-lock.json') }}`.
- **Saved at the end of the job**, in a post step, and only if the key didn't already exist.
  **Caches are immutable:** an existing key is never overwritten. A new content needs a new key.
- **`restore-keys`:** fallback prefixes. If there's no exact match, the most recent cache whose
  key starts with a prefix is restored. Good for download caches, where an older cache still
  saves most downloads.
- **`cache-hit` output:** `true` **only on an exact key match**, not on a `restore-keys` match.
  This is what you use to skip steps.
- **Scope:** a branch can use its own caches and those of the default branch (`main`). A pull
  request can read `main`'s cache, but `main` can't read a PR's cache.
- **Limits:** 10 GB per repository. Caches not used for 7 days are deleted, and the oldest go
  first when the limit is reached.

### 2. What to cache: `~/.npm` or `node_modules`?

There are two candidates, and they behave very differently:

| | `~/.npm` (npm's download cache) | `node_modules` (installed packages) |
|---|---|---|
| Contains | compressed package tarballs | unpacked, installed packages |
| Size here | about 17 MB | about 88 MB |
| On a hit, you still run | `npm ci`, which unpacks from the cache instead of downloading | **nothing**, the install step can be skipped |
| Saves | download time | download **and** install time |
| Simplest setup | `actions/setup-node` with `cache: npm` | `actions/cache` with your own key |
| Risk | low: npm checks every package | the key must capture everything that changes the installed result |

The important detail: **`npm ci` deletes `node_modules` before installing.** If you restore
`node_modules` from the cache and then run `npm ci` anyway, the restore was wasted work. A
`node_modules` cache only pays off when the install step is skipped on an exact hit:

```yaml
- name: Install dependencies
  if: steps.<cache-step-id>.outputs.cache-hit != 'true'
  run: npm ci
```

The Day 3 README said caching `node_modules` "doesn't help with `npm ci`." That's true as long
as `npm ci` always runs. Skipping it on a hit is what changes the picture.

### 3. Designing a good cache key

A key has to change **whenever the cached content would be different**, and **only then**:

| Part of the key | Why |
|---|---|
| `runner.os` | packages with native code are built for one OS |
| Node version | native modules are built for one Node version (important with a matrix) |
| `hashFiles('…/package-lock.json')` | any dependency change creates a new key |
| a manual prefix like `v1-` | lets you throw away all caches by bumping it |

Too broad (`cache-v1`) and you restore outdated packages. Too narrow (including the commit SHA)
and every run is a miss.

For `node_modules`, **don't add `restore-keys`**: a prefix match restores an old `node_modules`,
`cache-hit` is `false`, so `npm ci` runs anyway and deletes it.

### 4. What caching can and can't speed up

A run is more than the install step:

```
[ queue + runner start ] [ checkout ] [ setup Node ] [ install ] [ test ] [ build ] [ save cache ]
                                                      ^^^^^^^^^
                                                      the only part caching shortens
```

If the install step is a large part of the run, caching cuts the time a lot. If it's small,
the total barely moves, no matter how good the cache is. This is the same lesson as on Day 2,
where a tiny app couldn't reach 50% because the fixed overhead dominated. Measure each step,
not only the total.

### 5. Measuring properly

- **Compare like with like:** the first run with an empty cache (cold), runs with a warm cache,
  and a run after a dependency change.
- **Several runs:** GitHub runner times vary by a few seconds, so look at a few runs, not one.
- **Per-step timings** show where the time goes: `gh run view <id> --json jobs` includes the
  start and end time of every step.
- **Cache hit rate:** the share of runs where the restore had an exact hit. The cache step's log
  says "Cache restored from key: …" or "Cache not found for input keys: …".

---

## Baseline: the slow workflow

Measured on GitHub (`ubuntu-latest`), four runs on 2026-12-03: one from the push, three
triggered by hand one after another. "Total" is the run from creation to completion, including
the wait for a runner. GitHub reports step times in whole seconds.

| Run | Total | Job | Install (`npm install`) | Test | Build | Rest (job setup, checkout, setup-node, post steps) |
|---|---|---|---|---|---|---|
| push | 20 s | 15 s | 4 s | 2 s | 1 s | ~8 s |
| manual 1 | 22 s | 18 s | 5 s | 1 s | 1 s | ~11 s |
| manual 2 | 23 s | 17 s | 7 s | 2 s | 2 s | ~6 s |
| manual 3 | 21 s | 17 s | 6 s | 3 s | 1 s | ~7 s |
| **Typical** | **~21 s** | **~17 s** | **~5.5 s** | ~2 s | ~1 s | ~8 s |

`npm install` reports "added 390 packages … in 4s" (the lock file lists 419, but some are
platform-specific and skipped on Linux).

**What this means for the 40% target:** the install step is only about **a third of the job**
(~5.5 of ~17 s). Even if caching removed it completely, the job would get about 30–35% faster.
The rest is fixed overhead per job (runner setup, checkout, Node setup) plus test and build,
which caching dependencies doesn't touch. The challenge's "5+ minutes" assumes a much larger
project, where installing dominates the run.

## How to verify

```bash
# Trigger a run by hand (both workflows have workflow_dispatch)
gh workflow run day-04-slow-ci.yml
gh workflow run day-04-fast-ci.yml

# List recent runs and their durations
gh run list --workflow=day-04-fast-ci.yml --limit 10

# Per-step timings of one run (seconds per step)
gh run view <run-id> --json jobs --jq '.jobs[].steps[]
  | "\(.name): \(((.completedAt | fromdate) - (.startedAt | fromdate)))s"'

# Was the cache hit?
gh run view <run-id> --log | grep -iE "cache (restored|not found|saved)"

# Which caches exist, and how big are they?
gh cache list
```

---

## My solution

The caching workflow is at the repo root:
[.github/workflows/day-04-fast-ci.yml](../.github/workflows/day-04-fast-ci.yml). It uses two
caches with different jobs:

| Cache | Key | `restore-keys` | When it's used |
|---|---|---|---|
| `day-04/node_modules` | `v1-<OS>-node-<exact Node version>-modules-<lock file hash>` | none | every run. An exact hit **skips `npm ci` completely** |
| `~/.npm` (download cache) | `v1-<OS>-npm-<lock file hash>` | `v1-<OS>-npm-` | only when `node_modules` missed, e.g. after a dependency change |

- **The exact Node version** (like `v24.22.3`, read with `node --version`) goes into the key,
  because `24.x` can resolve to a newer release at any time, and packages with native code are
  built for one version.
- **No `cache: npm` in `setup-node`**: it would restore `~/.npm` on every run, even when nothing
  gets installed.
- **`npm ci --prefer-offline --no-audit --no-fund`** on a miss: exact versions from the lock file,
  no extra calls to the npm registry.

### Results

Measured on GitHub on 2026-12-03/04: the slow and fast workflows alternated, triggered by hand
one after another. Medians, because single runs vary a lot (see below).

| Scenario | Slow | Fast | Improvement |
|---|---|---|---|
| Cold cache (first run) | 13 s job (same push) | 18 s job | **slower**: both caches miss, saving them takes 2 s |
| **Warm cache: dependency step** | 5 s `npm install` (n=11) | **1 s** cache restore (n=8) | **80% faster** |
| **Warm cache: job** | 17 s (all 11 runs), 19 s (7 runs in the same period) | **11.5 s** (n=8) | **32–39% faster** |
| Warm cache: whole run, incl. waiting for a runner | 22–23 s | 17 s | 23–26% faster |
| Dependency change | 18 s job | 20 s job | slower (see below) |
| Back to the old lock file (revert) | 10 s job | 11 s job, **exact hit** | the old cache is still there |

| | |
|---|---|
| **Cache hit rate** (`node_modules`) | **9 of 11 runs = 82%**: 100% of runs without a dependency change, the 2 misses are the cold run and the dependency change |
| **Cache size** | `node_modules` 13.5 MB, `~/.npm` 15.6 MB per version. All caches together **~63 MB** (target: under 500 MB) |

**Is the 40% target met?** Not quite: 32–39% for the job, depending on which slow runs you
compare against, and less for the whole run. The dependency step itself got 80% faster, but it
was only about a third of the job. The rest is overhead that every job has and that caching
dependencies doesn't touch. Same pattern as on Day 2: the challenge assumes a larger project
("5+ minutes"), where installing dominates.

### What the measurements showed

- **Runner noise is bigger than the savings.** `checkout` varied between 1 and 5 s and
  `setup-node` between 0 and 7 s, in both workflows. Single runs ranged from 9 to 23 s. Only the
  medians of 8+ runs per workflow gave a stable picture. With 3 runs the result would have been
  random.
- **The `~/.npm` fallback didn't pay off.** After the dependency change, `restore-keys` correctly
  restored the older download cache (16 MB), but `npm ci` still took 4 s instead of 5–6 s.
  Unpacking and linking 390 packages takes most of the install time, not downloading them. Add
  the 2 s restore and 3 s for saving both new caches, and the run was *slower* than without any
  cache. For this project, the `node_modules` cache alone would be simpler and just as fast. For a
  project with slow downloads (a big dependency tree, or a slow registry or proxy), the fallback
  would matter more.
- **The cache is compressed well:** 88 MB of `node_modules` is stored as 13.5 MB and restored in
  about 1 s.

### Learnings

- **Cache what lets you skip work, not just what saves downloads.** Caching only `~/.npm`
  (the common `cache: npm` one-liner) still runs `npm ci` every time. Caching `node_modules` and
  skipping `npm ci` on an exact hit removes the whole step.
- **`cache-hit` is only `true` on an exact key match.** That's what makes skipping safe: a
  `restore-keys` match never skips the install.
- **The key decides correctness.** OS, exact Node version and lock file hash: anything that
  changes the installed result has to be part of it. Too broad and you get stale packages, too
  narrow and every run is a miss.
- **A cache costs time too.** Restoring and saving aren't free. On a miss you pay for both, so a
  cache that rarely hits makes CI slower.
- **Measure many runs and compare medians.** GitHub runners vary by several seconds, more than
  many optimizations save. Alternating the two workflows avoids comparing a fast hour with a slow
  one.
- **Know where the time goes before optimizing.** The per-step baseline showed early that 40% was
  unlikely, and why.

---

## Resources

- [actions/cache](https://github.com/actions/cache) and its [examples](https://github.com/actions/cache/blob/main/examples.md)
- [GitHub Docs: Dependency caching](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching)
- [GitHub Docs: Cache limits and eviction](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#usage-limits-and-eviction-policy)
- [actions/setup-node: caching](https://github.com/actions/setup-node#caching-global-packages-data)
