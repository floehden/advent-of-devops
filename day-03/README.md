# Day 03 – Add GitHub Actions CI

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-3>
> **Difficulty:** Beginner · **Topic:** CI/CD

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Days 1 and 2 were about building a good container image by hand. Day 3 is about letting a machine
check every change automatically: **continuous integration (CI)**. Every push and pull request
runs the tests on a fresh machine, and GitHub shows a green check or a red X. Nobody has to
remember to run tests, and a broken change is caught before it's merged.

CI is the foundation for everything that follows. Day 4 makes this pipeline faster with caching,
and later days add security scans and deployments on top of it.

## Today's Challenge

### Scenario

Your team has been manually testing code before merging pull requests. This is slow,
error-prone, and doesn't scale. You need to set up automated testing that runs on every push.

### Task

Add a GitHub Actions workflow that runs tests on every push.

### Requirements

- [ ] Trigger on push and pull request events
- [ ] Run tests for the application
- [ ] Report test results
- [ ] Fail the build if tests fail

### Targets

- Workflow runs automatically on push
- All tests execute successfully
- Clear pass/fail status in the GitHub UI
- Runs in under 2 minutes

### Sample app

| File | Content |
|---|---|
| [app.js](app.js) | `add` and `multiply` (from the challenge, unchanged) |
| [app.test.js](app.test.js) | two Jest tests (from the challenge, unchanged) |
| [package.json](package.json) | from the challenge, unchanged |
| [package-lock.json](package-lock.json) | generated (Jest 29.7.0), needed for `npm ci` |

Run the tests locally:

```bash
cd day-03
npm ci
npm test
```

---

## Key concepts

### 1. The building blocks of GitHub Actions

```
.github/workflows/ci.yml        ← a workflow: one YAML file
 └─ on: push, pull_request      ← triggers: when it runs
 └─ jobs:
     └─ test:                   ← a job: runs on its own fresh VM (a "runner")
         runs-on: ubuntu-latest
         steps:                 ← steps run in order, in the same VM
           - uses: actions/checkout@v7      ← a reusable action
           - uses: actions/setup-node@v7
           - run: npm ci                    ← a shell command
           - run: npm test
```

- **Workflow:** a YAML file in `.github/workflows/`. A repo can have many.
- **Trigger (`on:`):** events like `push`, `pull_request`, a schedule, or a manual button
  (`workflow_dispatch`).
- **Job:** a group of steps on one runner. Jobs run **in parallel** unless one `needs:` another.
- **Step:** either `uses:` (an action from the marketplace) or `run:` (a shell command).
- **Runner:** the VM a job runs on. GitHub-hosted runners are free for public repos.

### 2. ⚠️ Workflows only work from the repo root

GitHub only reads workflows from **`.github/workflows/` at the root of the repository**. A
`day-03/.github/workflows/ci.yml` is ignored completely. In this repo, where every day has its own
folder, the workflow has to live at the root and point to `day-03/`:

```yaml
on:
  push:
    paths: ["day-03/**", ".github/workflows/check-app.yml"]   # only run when Day 3 changes
  pull_request:
    paths: ["day-03/**", ".github/workflows/check-app.yml"]

defaults:
  run:
    working-directory: day-03       # every `run:` step starts in day-03/
```

- **`paths:`** stops the workflow from running when you only change Day 1 or the root README.
- **`defaults.run.working-directory`** applies to `run:` steps only. Actions (`uses:`) have their
  own inputs for paths, for example `cache-dependency-path` in `setup-node`.

This is the same setup as a **monorepo**, where many projects share one repository.

### 3. How a build fails

There's no special "fail" command. **Every step fails if its command exits with a non-zero code**,
and a failed step stops the job and marks it red. Jest exits with `1` when any test fails, so
`npm test` alone already meets the requirement "fail the build if tests fail." The important part
is not to hide that, for example with `|| true` or `continue-on-error: true`.

`jest --ci` is useful in CI: it never writes new snapshots and fails instead of silently creating
them.

### 4. Reporting test results

"Report test results" can mean different levels:

| Level | How | Where you see it |
|---|---|---|
| Logs | the Jest output of the `npm test` step | the job log |
| Status check | the job's green check or red X | commits, PRs, branch protection |
| Job summary | write Markdown to `$GITHUB_STEP_SUMMARY` | the run's summary page |
| Test report | Jest writes JUnit XML (`jest-junit`), a reporter action turns it into a report | a check with every test listed |
| Artifact | upload a coverage or JUnit file with `actions/upload-artifact` | downloadable from the run |

### 5. Matrix builds

A **matrix** runs the same job with different values in parallel. It's the usual way to test
against several Node versions:

```yaml
strategy:
  matrix:
    node-version: [22, 24, 26]
```

As of December 2026, Node **22**, **24** and **26** are the LTS lines that still get updates.
The challenge page's example uses 22.x and 24.x.

### 6. Caching dependencies

`actions/setup-node` can cache npm's download cache (`~/.npm`) with one line:
`cache: npm`. In a subfolder, also set `cache-dependency-path: day-03/package-lock.json`, because
the cache key comes from the lock file.

The challenge page's "Advanced" example caches `node_modules` together with `~/.npm`. That
doesn't help with `npm ci`, because `npm ci` deletes `node_modules` first. Caching `~/.npm` is
enough. Day 4 is all about caching.

### 7. Good practices

| Practice | Why |
|---|---|
| `permissions: contents: read` | the workflow's token can only read the repo, so a compromised step can't push code |
| `timeout-minutes:` on the job | a hung job stops after a few minutes instead of the default 6 hours |
| `concurrency:` with `cancel-in-progress: true` | a new push cancels the outdated run for the same branch |
| `npm ci`, not `npm install` | uses the lock file exactly, same as on Day 2 |
| Pin action versions | `@v7` at least, or a full commit SHA for maximum supply-chain safety |

---

## How to verify

```bash
# Push and watch the run live
git push origin main
gh run list --workflow=check-app.yml
gh run watch                        # follow the latest run
gh run view --log                   # full log of the latest run

# Prove that a failing test turns the build red
echo "test('broken', () => expect(add(2, 2)).toBe(5));" >> day-03/app.test.js
git commit -am "test: deliberately failing test" && git push
gh run watch                        # → should fail with a red X
git revert --no-edit HEAD && git push   # back to green

# Prove the pull request trigger
git switch -c ci-check && git commit --allow-empty -m "ci: check PR trigger"
git push -u origin ci-check && gh pr create --fill
gh pr checks --watch
```

---

## My solution

The workflow lives at the repo root:
[.github/workflows/check-app.yml](../.github/workflows/check-app.yml).

- **Triggers:** `push` and `pull_request` on `main`, with a `paths:` filter, so it only runs when
  `day-03/` or the workflow itself changes.
- **Matrix:** one job per Node LTS version (22, 24, 26), running in parallel. `fail-fast: false`
  keeps the other versions running when one fails.
- **One test run per job:** `npm test -- --ci --coverage --reporters=default --reporters=github-actions`,
  piped through `tee` so the output can go into the summary.
- **Reporting on three levels:**
  - Jest's built-in `github-actions` reporter turns failing tests into **annotations** on the
    exact line, in the run and in pull request diffs,
  - a **job summary** with the full test output, written with `if: always()` so it's there for
    passing and failing runs,
  - the **coverage report** as a downloadable artifact per Node version.
- **Setup:** `npm ci` with npm caching through `actions/setup-node` (`cache-dependency-path`
  points into `day-03/`), and `defaults.run.working-directory: day-03`.
- **Safety:** `permissions: contents: read`, `timeout-minutes: 5`, and `concurrency` to cancel
  outdated runs.

### Results

Verified on GitHub:

| Check | Result |
|---|---|
| Runs on push | ✅ automatically on every push to `main` that touches Day 3 |
| Runs on pull request | configured, not tested (this repo pushes straight to `main`) |
| Tests on all versions | ✅ Node v22.23.5, v24.22.3 and v26.13.1, 2 of 2 tests each |
| Failing test turns the build red | ✅ all 3 jobs red, annotation at `day-03/app.test.js:12` |
| Reverting turns it green again | ✅ |
| Duration | ✅ **15–20 s** for the whole run, 10–14 s per job (target: under 2 minutes) |
| npm cache | ✅ saved on the first run, restored on later runs |

To test the failure case, I pushed a deliberately wrong test (`expect(add(2, 2)).toBe(5)`),
watched the run turn red with `gh run watch`, and reverted it.

### Learnings

- **Workflows only run from the repo root.** In a repo with one folder per day, the workflow goes
  to `.github/workflows/`, and `paths:` plus `working-directory` point it at `day-03/`.
- **A pipe hides failures with the default shell.** GitHub runs `run:` steps with `bash -e`, and
  a pipe only reports the exit code of its *last* command. `npm test | tee output.txt` exits `0`
  even when tests fail, so the build stays green. Setting `shell: bash` explicitly adds
  `-o pipefail`. I tested both locally: exit `0` without it, exit `1` with it.
- **A step that always fails hides real results.** My first version had an example "Deploy" step
  copied from the challenge page, but there's no `deploy` script. The first run's tests passed,
  and the run still went red. A red build has to mean "something is broken," or people learn to
  ignore it.
- **Referencing a matrix doesn't create one.** `${{ matrix.node-version }}` without a
  `strategy.matrix` is just empty, and `setup-node` silently uses whatever Node the runner has.
- **Indentation in YAML is meaning.** One missing indent under `with:` made `node-version` a key of
  the step instead of an input, and GitHub rejects the whole workflow.
- **Prove that CI can fail.** A pipeline that has only ever been green might never turn red. The
  deliberately failing test showed the whole chain works: exit code, red X, annotation on the
  right line.
- **Keep up with versions.** The challenge's examples use outdated action versions and Node 18,
  which reached end of life in April 2025. The current majors are `actions/checkout@v7` and
  `actions/setup-node@v7`.

---

## Resources

- [GitHub Actions documentation](https://docs.github.com/en/actions)
- [Workflow syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)
- [GitHub Marketplace: Actions](https://github.com/marketplace?type=actions)
- [actions/checkout](https://github.com/actions/checkout)
- [actions/setup-node](https://github.com/actions/setup-node)
