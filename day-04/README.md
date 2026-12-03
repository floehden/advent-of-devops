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
gh workflow run <your-workflow>.yml

# List recent runs and their durations
gh run list --workflow=<your-workflow>.yml --limit 10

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

<!-- TODO: add .github/workflows/<your-workflow>.yml at the repo root, then document results below -->

| Scenario | Slow | Cached | Improvement |
|---|---|---|---|
| Cold cache | – | – | – |
| Warm cache, no dependency change | – | – | – |
| Dependency change | – | – | – |
| Cache hit rate | – | – | – |
| Cache size | – | – | – |

**Learnings:**

- …

---

## Resources

- [actions/cache](https://github.com/actions/cache) and its [examples](https://github.com/actions/cache/blob/main/examples.md)
- [GitHub Docs: Dependency caching](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching)
- [GitHub Docs: Cache limits and eviction](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#usage-limits-and-eviction-policy)
- [actions/setup-node: caching](https://github.com/actions/setup-node#caching-global-packages-data)
