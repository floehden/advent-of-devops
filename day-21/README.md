# Day 21 – Create a Reusable Template Repo

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-21>
> **Difficulty:** Intermediate · **Topic:** Automation

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

A template repository for Node.js services: a new project starts with CI, git hooks, a container
image, docs and tests that already work, and one command makes the copy its own.

```
template/ (a GitHub template repository)
   │  "Use this template" / gh repo create --template: the files, one commit, no settings
   ▼
new repository ── scripts/init.sh ──► owner and name in README, package.json, docs, LICENSE
   │              (once; deletes itself; CI fails until it has run)
   ▼
scripts/setup.sh ──► npm ci, pre-commit hooks, .env, tests
   │
   ├─ commit:  whitespace, YAML/JSON, gitleaks, ESLint, Prettier, ShellCheck, actionlint, zizmor
   ├─ message: Conventional Commits
   ├─ push:    tests, 80% coverage
   └─ CI:      the same hooks + secrets in the whole history, Node 22 and 24, npm audit,
               image healthy / SIGTERM / Trivy;  weekly: security scan;  tag: image + release
```

`verify.sh` creates a project from the template the way GitHub does, and tests every promise above,
then the page's template, as given.

## Today's Challenge

### Description

Every new project needs the same setup: CI/CD, linting, testing, Docker, documentation. Build a
template repository with all of it, so new projects start in minutes.

### Task

Create a GitHub template repository with DevOps best practices: GitHub Actions workflows,
pre-commit hooks, Docker support, documentation templates, a testing framework and code quality
tools.

### Targets

- [x] Template repository created: [template/](template/), 45 files, published as
  [floehden/node-service-template](https://github.com/floehden/node-service-template) with the
  "Template repository" setting
- [x] CI/CD pipeline working: CI, release and weekly security workflows; on GitHub in the template
  and in a project made from it, including two releases (see [On GitHub](#on-github))
- [x] Pre-commit hooks configured: 16 on commit, one on the message, the tests before a push, a
  secret scan of the whole history for CI; verify.sh shows each kind blocking what it should
- [x] Dockerfile included: non-root, read-only filesystem, health check, clean SIGTERM, no fixable
  HIGH/CRITICAL vulnerabilities
- [x] README template complete: README, CONTRIBUTING, ARCHITECTURE, DEPLOYMENT, CHANGELOG,
  SECURITY, issue forms, pull request template
- [x] New projects can use the template:
  [floehden/node-service-demo](https://github.com/floehden/node-service-demo), created with
  `gh repo create --template`; and in every CI run here, verify.sh makes one the same way

### Sample app (from the page)

None: the page lists `src/index.js` and `tests/index.test.js` in its structure, but doesn't show
them.

### Solution and validation (from the page)

- **Structure** ([page/structure.txt](page/structure.txt)): 31 files.
- **README template** ([page/README-template.md](page/README-template.md), its commands in
  [page/readme-commands.sh](page/readme-commands.sh)).
- **Workflows**: [page/ci.yml](page/ci.yml) (tests on Node 22 and 24, Codecov, a Docker smoke
  test, Trivy with SARIF upload, `npm audit`) and [page/release.yml](page/release.yml) (a GitHub
  release and a Docker Hub image on tags).
- **Hooks** ([page/pre-commit-config.yaml](page/pre-commit-config.yaml)): pre-commit-hooks,
  ESLint and Prettier mirrors, and `npm test` on every commit.
- **[page/Dockerfile](page/Dockerfile)** (two stages, non-root, `HEALTHCHECK`),
  **[page/setup.sh](page/setup.sh)**, **[page/package.json](page/package.json)** (Jest, TypeScript,
  ESLint 8, husky), **[page/CONTRIBUTING.md](page/CONTRIBUTING.md)**.
- **Use it** ([page/create-template.sh](page/create-template.sh),
  [page/use-template.sh](page/use-template.sh)) and a **checklist**
  ([page/checklist.sh](page/checklist.sh)): template flag, CI runs, a commit runs the hooks,
  `docker build`, `npm test`, `ls docs/`.

## Key concepts

### What a template repository copies

"Use this template" (or `gh repo create --template`) creates a new repository with the template's
files in a single commit: no history, no link back. It doesn't copy **settings**: branch
protection and rulesets, secrets and variables, environments, the Actions and security settings.
So a template can't enforce anything by itself; what it ships has to work in a fresh repository
without secrets. Two consequences here:

- The release workflow publishes to GitHub's registry with `GITHUB_TOKEN`, which every repository
  has. The page's pushes to Docker Hub with `DOCKER_USERNAME`/`DOCKER_PASSWORD`, which a new
  repository doesn't have, so its first release fails.
- What has to be set by hand is listed in [DEPLOYMENT.md](template/docs/DEPLOYMENT.md#repository-settings).

Templates also don't update the projects made from them: a fix in the template reaches no
existing project. That's why the actions, the base image and the dependencies are kept current by
Dependabot in each project, not by the template.

### Placeholders, and a template's own CI

A template has to name *something*: the package, the badges, the image, the code owners. Mine
uses `template-owner/project-template` everywhere, and [init.sh](template/scripts/init.sh)
replaces it once with the new repository's owner and name (from its git remote), then deletes
itself.

The template's own CI must run too, with the placeholders in place. The CI step that fails on
leftover placeholders runs only `if: ${{ !github.event.repository.is_template }}`: the template
repository has the "Template repository" setting, a new one doesn't. So a project that skipped
`init.sh` fails its first CI run, with the fix in the error message.

### A hook is a convenience, CI is the gate

Hooks run on the developer's machine, if they're installed, and `git commit --no-verify` skips
them. They catch problems early and cheaply; they enforce nothing. Everything a hook checks, CI
checks again: `pre-commit run --all-files` with the same configuration and versions.

That isn't quite enough for secrets. The gitleaks hook scans the *staged* changes; in CI, with
nothing staged, it finds nothing, even when a secret is in the last commit. A second hook in the
`manual` stage scans the whole history (`gitleaks git`), and CI runs it with the full history
checked out. verify.sh shows both: the token committed with `--no-verify`, missed by the first,
found by the second.

### Pinning actions

`uses: actions/checkout@v7` runs whatever the tag points to when the job starts, and a tag can be
moved. In March 2025, the tags of `tj-actions/changed-files`, an action used in thousands of
repositories, were moved to a commit that printed the workflows' secrets into their build logs. A commit SHA can't be moved. Dependabot
updates SHAs like versions (the comment `# v7.0.1` keeps them readable), and zizmor fails any
workflow with an unpinned action.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Repository | a new GitHub repository with the template setting | [template/](template/) here, copied to [floehden/node-service-template](https://github.com/floehden/node-service-template); verify.sh simulates "Use this template" (files, one commit, a remote) | here it's tested in every CI run of this repository; the published copy is what people use |
| Language | JavaScript sources, `tsc` build, `dist/` | JavaScript, no build step | `tsc` without TypeScript or a `tsconfig.json` builds nothing; a TypeScript template is a different template |
| Tests | Jest 29 | `node:test` with coverage thresholds | built into Node, no dependency; the page's "80% coverage" is enforced, not just written down |
| Hooks | pre-commit **and** husky | pre-commit | they conflict, see [Comparison](#comparison-with-the-reference-solution) |
| ESLint, Prettier in hooks | `mirrors-eslint` (ESLint 8), `mirrors-prettier` | ESLint 10 and Prettier 3 from `node_modules` | ESLint 8 is end of life, `mirrors-prettier` is archived; one version list (package-lock.json) |
| Coverage upload | Codecov | the coverage table in the job log | a token per repository; not something a template can provide |
| Trivy results | SARIF upload to code scanning | job fails on fixable HIGH/CRITICAL | code scanning needs GitHub Advanced Security on private repositories; a SARIF upload alone never fails the build |
| Release | Docker Hub with secrets | GitHub's registry with `GITHUB_TOKEN`, provenance attestation | works in every new repository |
| Kubernetes, `deploy.sh`, `test.sh` | in the structure, not shown | not done | deployment differs per team; DEPLOYMENT.md covers the image |

## Tools

| Tool | Version | For |
|---|---|---|
| Node.js, Express | 24 (CI also 22), 5.3 | the service |
| ESLint, Prettier | 10.17, 3.10 | lint, formatting |
| pre-commit, pre-commit-hooks | 4.7.0, 6.0.0 | hooks |
| gitleaks, ShellCheck, actionlint, zizmor | 8.30.1, 0.12.0, 1.7.12, 1.33.1 | secrets, scripts, workflows |
| conventional-pre-commit | 4.5.0 | commit messages |
| Docker, Trivy | 28, 0.77.0 | image, vulnerability scan |

## How to verify

```bash
cd day-21
(cd template && npm ci && npm test)   # 17 tests, coverage thresholds

./verify.sh       # ~1 minute with a warm pre-commit cache; KEEP=1 keeps the new project
./mutate.sh no-gitleaks        # then ./verify.sh must fail
./mutate.sh no-coverage-gate
./mutate.sh page-dockerfile
./mutate.sh restore
```

Requires Node.js, Docker, pre-commit, Trivy, git, jq and perl.

---

## My solution

### Files

| File | What |
|---|---|
| [template/](template/) | the template repository, see its [README](template/README.md) |
| [template/scripts/init.sh](template/scripts/init.sh) | once in a new repository: owner and name instead of the placeholders |
| [template/scripts/setup.sh](template/scripts/setup.sh) | dependencies, hooks, `.env`, tests; safe to run again |
| [template/scripts/release-notes.sh](template/scripts/release-notes.sh) | a version's CHANGELOG section, for the release |
| [template/.pre-commit-config.yaml](template/.pre-commit-config.yaml) | the hooks |
| [template/.github/](template/.github/) | CI, release and security workflows, Dependabot, issue forms, PR template, CODEOWNERS |
| [verify.sh](verify.sh), [mutate.sh](mutate.sh) | check, break on purpose |
| [page/](page/) | the page's code blocks, unchanged (3 version strings restored from the site's e-mail obfuscation) |

### Design decisions

- **Every check runs twice: hook and CI.** Hooks give feedback in seconds; CI makes sure. Both
  use the same configuration file, so they can't drift apart.
- **Tests before push, not before commit.** The page runs `npm test` on every commit; slow
  commits teach `--no-verify`. Here commits check what changed, and a push runs the tests.
- **ESLint and Prettier from `node_modules`.** As `language: system` hooks, they use the
  versions from package-lock.json, the same as `npm run lint` and the editor. The page's mirrors
  carry a second version list.
- **Coverage counts every file.** Node's coverage only reports files a test loads. A test loads
  every source file, so a new module without tests lowers the coverage instead of being invisible
  (found by verify.sh, see below).
- **No package managers in the image.** npm, yarn and corepack are removed from the final stage:
  the 22 HIGH findings in `node:24-alpine` are all in npm's `tar`. The image isn't smaller (the
  base layers stay), but nothing in the running container can install anything.
- **Pinned everything**: actions by SHA, the base image by digest, hook versions by tag, npm by
  lock file. Dependabot proposes updates weekly, grouped, after a 7-day cooldown (most
  compromised packages are pulled within days).
- **The release checks itself.** Tag, `package.json` version and a CHANGELOG section have to
  agree; tests run again; the image gets a signed provenance attestation; the release notes are
  the CHANGELOG section. No caches in the release job (zizmor's finding: a poisoned cache would be
  shipped).

### Results

On a MacBook (OrbStack), with a warm pre-commit cache: `verify.sh` takes about 60 s, **37 of 37**.
Cold, `setup.sh` takes 42 s, most of it to build the hook tools (gitleaks, actionlint, zizmor).

| Check | Result |
|---|---|
| Template | 45 files; 18 action references, all pinned to a SHA; read-only permissions, no persisted credentials |
| `init.sh` | 21 placeholders before (CI's check fails), none after; `Example-Org/My-Service` in badges, `my-service` as package, `ghcr.io/example-org/my-service` (the registry needs lowercase) |
| `setup.sh` | 3 hook types installed, `.env` created and ignored, tests pass; runs again without changes |
| Hooks on all files | 16 pass (the CI step) |
| Blocked | a GitHub token, the commit message `test`, an unused variable, unformatted code, a push with an untested module (71% function coverage), a push with a failing test |
| `--no-verify` | skips them all; the gitleaks hook in `run --all-files` misses the committed token, the history scan finds it |
| Image | 169 MB; user 1000; no npm; healthy after 6 s on a read-only filesystem; `docker stop`: exit 0 in under a second |
| Trivy | 0 fixable HIGH/CRITICAL; the base image alone: 22 HIGH |
| Template tests | 17 pass; 100% lines, 93% branches, 91% functions |

**CI** ([run 50157826739](https://github.com/floehden/advent-of-devops/actions/runs/50157826739),
GitHub runner, cold pre-commit cache): verify.sh 37 of 37; `setup.sh` 52 s, the image healthy
after 5 s, zizmor 29 findings in the page's workflows. The mutations: `no-gitleaks` 3 failed,
`no-coverage-gate` 1 failed, `page-dockerfile` 1 failed; after `restore`, 37 of 37 again.

### What the tests found

**The mutations.** Each must make verify.sh fail, and does; `./mutate.sh restore` repairs it, and
verify.sh passes again (37 of 37):

- `no-gitleaks`, only `detect-private-key` like the page: **3 failed**. The token is committed,
  and there's no history scan to find it afterwards.
- `no-coverage-gate`, `npm test` without thresholds: **1 failed**. The push with the untested
  module goes through.
- `page-dockerfile`: **1 failed**. The build stops at `npm run build`: there's no build step to
  run (the image checks after it are skipped).

**My mistakes.**

- **A test that hung.** `PORT=0` (any free port) was "invalid" in my config, so the server
  exited at once, and the shutdown test waited for a "listening" that never came. Port 0 is now
  valid, and the test fails as soon as the process exits.
- **`init.sh` edited `setup.sh`.** setup.sh looked for the placeholder by its literal name, and
  init.sh replaced it there too. setup.sh now only checks whether init.sh is still there; the CI
  check and init.sh write the pattern as `template[-]owner`, which doesn't match itself.
- **Uppercase image names.** `Example-Org/My-Service` made `ghcr.io/Example-Org/My-Service`; the
  registry only accepts lowercase. init.sh lowercases image references; the release workflow too.
- **"Smaller image".** My Dockerfile comment said removing npm makes the image smaller. Measured:
  169 MB before and after, because the base layers keep their files.
- **Invisible code.** An untested new module didn't lower the coverage at all: Node doesn't report
  files no test loads. Found while writing the coverage check; fixed with a test that loads all
  sources.
- **The secret scan in CI.** My first CI ran gitleaks only as a hook with `--all-files`, which
  scans staged changes, which in CI are none. verify.sh's `--no-verify` test caught it.
- zizmor's first run on the template: `setup-node` caches by default since v5, also in the release
  job. Turned off there.
- **Release notes with link references.** The first real release, 0.1.0, had the CHANGELOG's
  link references (`[Unreleased]: https://…`) at the end of its notes: my awk one-liner in the
  workflow read on to the end of the file after the last section. Only a real release showed it.
  Now [release-notes.sh](template/scripts/release-notes.sh) with 4 tests; 0.1.1's notes are right.

**The first CI run.** 36 of 37: "zizmor found nothing in the page's workflows". GitHub's runners
force coloured output, so every zizmor line started with an escape code, and verify.sh's
`grep '^error\['` matched none of them. Reproduced locally with `FORCE_COLOR=1`. verify.sh now
runs zizmor and actionlint with `NO_COLOR=1` and strips escape codes before matching.

### Comparison with the reference solution

Measured on the page's files (verify.sh, section 5), with `node_modules/` ignored where noted:

| | Page | Measured / mine |
|---|---|---|
| `npm ci` (CI's first step) | no package-lock.json | fails: "can only install with an existing package-lock.json" |
| `npm test` | Jest, `tests/index.test.js` not shown | fails: "No tests found" |
| `npm run lint` | ESLint 8, no configuration | fails; ESLint 8 has been end of life since October 2024 (`npm warn deprecated eslint@8.57.1`) |
| `npm run build` | `tsc`, no TypeScript, no tsconfig.json | fails |
| husky and pre-commit | `prepare: husky install` and `pre-commit install` in setup.sh | husky sets `core.hooksPath=.husky`, then pre-commit refuses: "Cowardly refusing to install hooks with `core.hooksPath` set" |
| setup.sh | `pip install pre-commit` | on Debian (node:24 image + python3-pip): "externally-managed-environment" (PEP 668), as on Ubuntu 24.04 and Homebrew Python; mine uses uv, pipx or brew |
| Its own hooks | `pre-commit run --all-files` | fail on its own files: prettier, and the tests hook (with `node_modules/` ignored) |
| Dockerfile | `npm ci --only=production`, then `npm run build` | fails without a lock file; with one, `prepare` runs `husky`, which `--only=production` didn't install: `husky: not found`. Behind that, by reading: `tsc` isn't installed either, and `healthcheck.js` isn't copied into the image |
| `ci.yml`, `release.yml` | tags (`@v7`), no `permissions` in ci.yml | zizmor: 29 findings, 11 high (10 unpinned actions, cache poisoning); actionlint: 4 (unquoted variables) |
| Trivy step | SARIF upload, no `exit-code` | never fails the build; mine fails on fixable HIGH/CRITICAL |
| Release | Docker Hub with secrets | a repository from the template has no secrets: fails; mine uses `GITHUB_TOKEN` |
| `detect-private-key` | the only secret check | misses a GitHub token (mutation `no-gitleaks`) |
| Checklist "`git commit -m "test"` should run hooks" | | runs them, and the commit-msg hook rejects it: not in the page's own commit format, `type(scope): subject`. Neither is its CONTRIBUTING example, `git commit -am 'Add some feature'` |
| Checklist "CI runs" | look at the Actions tab | each CI step run by verify.sh, in a new project |

What the page gets right: the list of what every project needs (CI, hooks, Docker, docs,
CONTRIBUTING, CHANGELOG), the non-root container with a health check, a setup script, Conventional
Commits and Keep a Changelog, and its don'ts: no secrets, `.env.example`, no hardcoded values.

### Learnings

- **A template is code: test it like code.** The page's template fails at its first CI step,
  and nobody notices until the first project uses it. verify.sh creates a project from mine in
  every CI run.
- **Templates copy files, not settings.** Whatever needs a secret or a setting won't work in a
  new repository. Prefer what every repository has (`GITHUB_TOKEN`), and list the rest.
- **Hooks are for speed, CI is for certainty.** `--no-verify` exists; CI runs the same hooks
  again, and some, like a secret scan, need a different mode in CI.
- **Test that the gate closes.** verify.sh checks that a secret, a bad message, a lint error and
  missing tests are *blocked*, not only that a clean project passes. That found two gaps in my own
  template.
- **Pin and let a bot update.** SHAs, digests and lock files make builds reproducible and tags
  harmless; Dependabot keeps them from going stale.
- **Some things only a real run shows.** The release notes bug passed every local check; the
  first real release showed it in a minute.

### On GitHub

[floehden/node-service-template](https://github.com/floehden/node-service-template), with the
"Template repository" setting, and
[floehden/node-service-demo](https://github.com/floehden/node-service-demo), created from it with
`gh repo create --template`. Both public.

| Step | Result |
|---|---|
| Template: first push | CI passes; "No template placeholders left" **skipped**: `is_template` is true |
| Demo: created | one commit, "Initial commit", no history; the setting `isTemplate` false, `templateRepository` the template |
| Demo: first CI run | **fails** at "No template placeholders left", with 21 placeholders listed and the fix in the error. Tests and image pass |
| Demo: `init.sh`, `setup.sh`, commit, push | hooks run on the commit, the tests before the push; CI passes, 4 jobs |
| Demo: tag `v0.1.0` | release workflow passes: `ghcr.io/floehden/node-service-demo:0.1.0` for amd64 and arm64, a GitHub release. Public (the package inherits the repository's visibility): `docker pull` works without logging in, and the image gets healthy |
| Provenance | `gh attestation verify oci://ghcr.io/floehden/node-service-demo:0.1.0 --owner floehden`: signed by `release.yml` at `refs/tags/v0.1.0`; with `--signer-workflow` set to `ci.yml`, verification fails, as it should |
| Release notes | 0.1.0: the CHANGELOG section **plus its link references** (see My mistakes); fixed in the template, then in the demo, released as 0.1.1: right |
| Badges | the demo's: "passing". The template's own: **404**, they point to the placeholder `template-owner/project-template` |
| CODEOWNERS | in the template: "Unknown owner" for `@template-owner` |
| Dependabot | runs at once in both (npm, actions, Docker); no pull requests: everything is current, and the 7-day cooldown |

The two template-only findings (badges and CODEOWNERS) are the price of fixed placeholders: the
template repository itself shows them as they are. A different design would let the template
carry its real name and have init.sh replace whatever `package.json` names.

The fix for the release notes had to be committed twice, to the template and to the demo:
**a template's changes don't reach the projects made from it.**

---

## Resources

- [GitHub: creating a template repository](https://docs.github.com/en/repositories/creating-and-managing-repositories/creating-a-template-repository), [creating a repository from a template](https://docs.github.com/en/repositories/creating-and-managing-repositories/creating-a-repository-from-a-template)
- [pre-commit](https://pre-commit.com/), [gitleaks](https://github.com/gitleaks/gitleaks), [zizmor](https://docs.zizmor.sh/), [actionlint](https://github.com/rhysd/actionlint)
- [GitHub: security hardening for GitHub Actions](https://docs.github.com/en/actions/security-for-github-actions/security-guides/security-hardening-for-github-actions)
- [Dependabot options: cooldown, groups](https://docs.github.com/en/code-security/dependabot/working-with-dependabot/dependabot-options-reference)
- [Node.js test runner: coverage](https://nodejs.org/api/test.html#collecting-code-coverage)
- [PEP 668: externally managed environments](https://peps.python.org/pep-0668/)
- [Conventional Commits](https://www.conventionalcommits.org/), [Keep a Changelog](https://keepachangelog.com/)
