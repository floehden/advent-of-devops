# Day 15 – Bash Scripting Day

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-15>
> **Difficulty:** Beginner · **Topic:** Automation

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

A deployment by hand is a list of commands, and every time someone runs it, they can forget one,
mix up an environment or miss an error. Today that list becomes a script. Not a script that runs
the commands in a row, but one that **checks before it changes anything, knows when it failed, and
puts things back when it did**:

```
deploy.sh dev 1.2.0
  │
  ├─ check: arguments, config, tools, Docker, cluster ──── fails → exit 2/3, nothing changed
  ├─ build + push (or reuse the image from the registry)
  ├─ apply ── rollout ── verify (digest on every pod, /health, /version)
  │              │           │
  │              └─ fails ───┴──→ rollback to the previous revision → exit 1
  └─ SIGINT/SIGTERM at any point after apply ──────────→ rollback → exit 130/143
```

Plus two helpers from the page: `check-health.sh` (are the pods healthy?) and `backup.sh` (export
the app's Kubernetes resources). Everything runs against a local kind cluster with a local
registry, and `test.sh` exercises each path, including the failures.

## Today's Challenge

### Description

You're tired of running the same deployment commands manually. It's time to automate repetitive
tasks with bash scripts. Today, you'll create a production-ready deployment script with proper
error handling, logging, and validation.

### Task

Write a bash script to automate application deployment.

### Requirements

- Check prerequisites (Docker, kubectl, etc.)
- Validate inputs and configuration
- Build and tag Docker image
- Push to registry
- Deploy to Kubernetes
- Verify deployment success
- Include error handling and logging

### Targets

- [x] Script runs without errors
- [x] Proper error handling
- [x] Colored output for readability
- [x] Logging to file
- [x] Rollback on failure
- [x] Help documentation

### Result and validation (from the page)

```bash
chmod +x deploy.sh check-health.sh backup.sh
./deploy.sh --help
./deploy.sh --dry-run dev 1.0.0
./deploy.sh dev 1.0.0          # [INFO] ... [SUCCESS] === Deployment Complete ===
./check-health.sh dev app=myapp   # one line per pod, "Ready: 2/2", "✓ All pods healthy"
./backup.sh                    # backups/backup-<timestamp>.tar.gz, old backups cleaned up
```

Testing checklist: 1. executable, 2. help works, 3. `./deploy.sh invalid 1.0.0` exits with an
error, 4. dry run makes no changes, 5. `[ -f logs/deploy-*.log ]`, 6. introduce an error and check
that the script exits.

### Advanced techniques and best practices (from the page)

Parallel execution with `&` and `wait`, a spinner, a `confirm` prompt. Do: strict mode
(`set -euo pipefail`), quote variables, check exit codes, use functions, log everything, clean up
with `trap`. Don't: ignore errors, use `eval`, parse `ls`, forget quotes, use `cat` needlessly.

---

## Key concepts

### Strict mode, and where it stops working

`set -euo pipefail` makes a script stop at the first failing command (`-e`), on an unset variable
(`-u`), and when any command of a pipeline fails (`pipefail`). It's the right default, with gaps
worth knowing:

- **`set -e` is switched off inside anything that's tested.** In `step || exit 1` or
  `if step; then`, a failing command *inside* `step` doesn't stop it: `step` runs on and returns
  the status of its last command. A function meant to be called that way has to check its commands
  itself. That's how all steps in `deploy.sh` are written.
- **`local x=$(cmd)` hides `cmd`'s failure**: `local` succeeds. Declare first, assign second.
- **`set -E`** (errtrace) makes the `ERR` trap fire in functions too; without it, only at the top
  level.

### Traps: cleanup, signals, and the foreground-command catch

- `trap handler EXIT` runs on *every* exit: normal, `exit 1`, `set -e`, a signal. It's the one
  place for cleanup and, here, for the rollback decision.
- `trap handler INT TERM` turns Ctrl+C and `kill` into a controlled stop.
- **Bash runs a trap only after the current foreground command has finished.** A
  `kubectl rollout status --timeout=5m` in the foreground delays a SIGTERM handler by up to five
  minutes. Run long commands in the background and `wait` for them: `wait` returns as soon as a
  signal arrives. Measured below: 1 s instead of 58 s.

### A deployment you can roll back

- **Deploy by digest, not by tag.** `myapp:1.2.0` can be pushed again with other content;
  `myapp@sha256:…` can't. The digest is what gets verified on every pod.
- **Versions are immutable: build once, deploy many.** If the registry already has `1.2.0`, it's
  deployed as it is, never rebuilt. Staging and prod get the exact bytes dev tested.
- **`maxUnavailable: 0`** keeps the old pods until new ones are ready, and
  **`progressDeadlineSeconds`** makes `kubectl rollout status` fail after 60 s without progress
  instead of waiting for its whole timeout.
- **`kubectl rollout undo --to-revision=N`** restores the pod template of revision N (remember N
  before deploying). It doesn't restore the Deployment's own labels or annotations.

### Config is data, not code

`source config/prod.env` would run whatever is in the file: a value like `$(curl … | sh)` included.
The page warns about `eval`; `source` is the same thing for files. `deploy.sh` *parses* the config:
`KEY=VALUE`, only known keys, values only from `[A-Za-z0-9._:/@-]`.

---

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Registry | `docker.io/myapp` | local registry `localhost:5001` (a `registry:3` container, wired into kind) | real pushes and pulls without an account |
| App | – (the page has none) | [app/](app/): Go, ~70 lines, `/health` and `/version`; distroless, 8.5 MB | the deployment can ask the app which version it is |
| Environments | `dev` | `dev`, `staging`, `prod` in [config/](config/), one namespace each; prod asks for confirmation | promotion and confirmation are part of a real deployment |
| Image reference | tag | digest | what's verified is exactly what runs |
| Dry run | "should not make changes" | also validates against the API server (`--dry-run=server`) and shows `kubectl diff` | a dry run that checks nothing doesn't prove anything |
| Log file | `logs/deploy-<timestamp>.log` | `logs/deploy-<env>-<timestamp>.log`, with every command and its output | which environment, and what exactly ran |
| Backup | "create backup" | Kubernetes resources of every environment's namespace, cleaned for re-applying, `.sha256`, retention | a backup of what this script deploys; restored in the tests |
| Shell | bash | bash 3.2 (macOS) **and** bash 5 (CI) | macOS still ships 3.2 |

## Tools

| Tool | Version | For |
|---|---|---|
| bash | 3.2.57 (macOS), 5.x (CI) | the scripts |
| Docker + buildx | 29.8 (OrbStack) | build, push, read digests from the registry |
| kind | 0.34 local, 0.33 CI | the cluster (Kubernetes 1.37) |
| registry | 3.1.4 | the local registry |
| kubectl | 1.37 | deploy, rollout, port-forward |
| jq | 1.8 | `backup.sh`: clean the exported resources |
| curl | – | `deploy.sh`: health and version check |
| shellcheck | 0.12.0 local | all scripts |
| kubeconform | 0.8.0 | the rendered manifest |

## How to verify

```bash
cd day-15
./cluster.sh up                       # registry on localhost:5001 + kind cluster advent-day15

./deploy.sh --help
./deploy.sh --dry-run dev 1.0.0
./deploy.sh dev 1.0.0
./check-health.sh dev app=myapp
./backup.sh

./test.sh                             # 81 tests, ~2.5 minutes
./cluster.sh down
```

---

## My solution

### Files

| File | Content |
|---|---|
| [deploy.sh](deploy.sh) | the deployment: validate, prerequisites, confirm, lock, build/push, apply, rollout, verify, rollback |
| [check-health.sh](check-health.sh) | pods of a selector: phase, ready, restarts, waiting reason; exit 0 only if all are healthy |
| [backup.sh](backup.sh) | resources of the environments' namespaces → `backups/backup-<ts>.tar.gz` + `.sha256`, retention |
| [lib/common.sh](lib/common.sh) | shared: colors, logging, `run` (command + output into the log, interruptible), config parser |
| [config/](config/) | `dev.env`, `staging.env`, `prod.env` |
| [k8s/app.yaml](k8s/app.yaml) | Deployment and Service template |
| [app/](app/) | the app and its Dockerfile |
| [cluster.sh](cluster.sh), [kind-config.yaml](kind-config.yaml) | local registry and cluster |
| [test.sh](test.sh) | 81 tests |
| [../.github/workflows/day-15-bash-deploy.yml](../.github/workflows/day-15-bash-deploy.yml) | CI: cluster, registry, `test.sh` on bash 5 |

### How `deploy.sh` works

| Step | What it does | On failure |
|---|---|---|
| Arguments | environment matches `^[a-z][a-z0-9-]*$` and has a config file; version is semver (no `latest`, ≤ 63 characters for the label) | exit 2 |
| Config | parsed, not sourced; known keys only; every value checked (namespace name, replicas 1–99, timeout `120s`, …) | exit 2 |
| Logging | `logs/deploy-<env>-<ts>.log`: every message with a timestamp, every command line and its full output, no colors | – |
| Prerequisites | `docker`, `kubectl`, `curl`, `git`; Docker daemon; buildx; the context exists; the cluster answers `/readyz`. All missing commands at once | exit 3 |
| Confirmation | environments with `CONFIRM=true` ask; without a terminal only `--yes` works | exit 2 |
| Lock | `mkdir .locks/deploy-<env>` (atomic); a lock whose process is gone is taken over | exit 1 |
| Image | in the registry already? deploy that digest. Otherwise build (`VERSION`, `COMMIT` as build args and labels), push, read the digest from the registry | exit 1 |
| Render | placeholders in `k8s/app.yaml` replaced; a leftover placeholder stops it | exit 1 |
| Dry run | server-side dry run and `kubectl diff` (client-side if the namespace doesn't exist yet), then stop | exit 1 |
| Apply | remembers the current revision and version, creates the namespace, `kubectl apply` | rollback |
| Rollout | `kubectl rollout status` (fails after 60 s without progress) | rollback |
| Verify | every running pod ready and on the deployed digest; via the Service: `/health` 200 and `/version` = the version | rollback |
| Rollback | diagnostics (pods, events, logs) into the log; `rollout undo --to-revision=<previous>` and wait; first deployment: delete it | exit 1; exit 4 if the rollback fails too |

Colors only on a terminal; `NO_COLOR` turns them off, `FORCE_COLOR` on. Warnings and errors go to
stderr. `kubectl` always runs with `--context` from the config, never the current context.

### Design decisions

- **The rollback decision is in one place**, the `EXIT` trap: if the script ends after the apply
  and before the verification succeeded, it rolls back, whatever the reason (failed step,
  unexpected error, signal). There's no path that leaves a half-done deployment.
- **Commands run through `run`**: in the background with `wait` (signals handled at once), output
  into the log, the last 15 lines on the console only if it fails. The console stays readable, the
  log has everything.
- **Verify asks the app.** A pod can be Ready and run the wrong image. The script compares the
  digest of every pod and asks `/version` through the Service.
- **The lock is local.** For a team, the lock belongs where deployments run: a CI concurrency group
  per environment.
- **No `eval`, no `source` of data, no parsing of `ls`.** Globs for files (backup retention), arrays
  for commands.
- **Backups leave out Secrets.** A tarball is not a safe place for them; they come from a secret
  store (Day 20).

### Results

The page's commands:

```
$ ./deploy.sh dev 1.0.0
[INFO] === Starting Deployment ===
[INFO] Environment: dev (kind-advent-day15, namespace myapp-dev)
[INFO] Version: 1.0.0
[INFO] Dry Run: false
[INFO] Log file: …/day-15/logs/deploy-dev-20261214-212844.log
[INFO] Checking prerequisites...
[SUCCESS] All prerequisites met
[INFO] Image localhost:5001/myapp:1.0.0 is already in the registry (sha256:c91165d6…): not rebuilding
[INFO] No current deployment: this is the first one
[INFO] Deploying to Kubernetes namespace: myapp-dev
[INFO] Waiting for rollout to complete (up to 120s)...
[SUCCESS] Deployment successful
[INFO] Verifying deployment...
[INFO] All 1 pod(s) ready and running sha256:c91165d6…
[SUCCESS] Health check passed
[SUCCESS] Deployment verified: the app reports version 1.0.0
[SUCCESS] === Deployment Complete: dev runs 1.0.0 ===

$ ./check-health.sh dev app=myapp
myapp-7cbb9c77c-jblrn: Running - Ready: true
Ready: 1/1
✓ All pods healthy

$ ./backup.sh
Creating backup: …/day-15/backups/backup-20261214-212847.tar.gz
  kind-advent-day15/myapp-dev: 2 resource(s)
[WARN] Skipping kind-advent-day15/myapp-prod: namespace not found
[WARN] Skipping kind-advent-day15/myapp-staging: namespace not found
Backup complete: …/day-15/backups/backup-20261214-212847.tar.gz
Old backups cleaned up: none to remove (1 of 7 kept)
```

A broken version (its `/health` returns 500):

```
$ ./deploy.sh --config broken.env dev 1.2.0
[INFO] Building Docker image: localhost:5001/myapp:1.2.0
[SUCCESS] Image built successfully
[INFO] Pushing Docker image: localhost:5001/myapp:1.2.0
[SUCCESS] Image pushed successfully (sha256:3f686359…)
[INFO] Current: revision 2, version 1.1.0
[INFO] Deploying to Kubernetes namespace: myapp-dev
[INFO] Waiting for rollout to complete (up to 90s)...
    Waiting for deployment "myapp" rollout to finish: 1 old replicas are pending termination...
    error: deployment "myapp" exceeded its progress deadline
[ERROR] Rollout didn't complete
[WARN] Rolling back...
[WARN] Rolled back to revision 2 (version 1.1.0)
[ERROR] === Deployment failed (exit code 1) === Log: …/logs/deploy-dev-20261214-210504.log
```

The old pod stayed up the whole time (`maxUnavailable: 0`); the log has the events
(`Readiness probe failed: HTTP probe failed with statuscode: 500`) and the pods' logs.

`./test.sh`, the summary of 81 tests (macOS, bash 3.2, 2 min 35 s):

| Group | Tests |
|---|---|
| Static | shellcheck on all scripts, `bash -n`, kubeconform `-strict` on the rendered manifest |
| Inputs, config | help; no arguments, invalid environment, a path as environment, `latest`, `1.0`, unknown option → 2; a config value `$(touch …)` → 2 and **the file isn't created**; unknown and missing keys, `REPLICAS=0` → 2; no `kubectl`/`docker`/`curl`/`git` on `PATH` → 3, all listed; colors off with `NO_COLOR`, on with `FORCE_COLOR` |
| Dry run | exit 0, no namespace created, no image pushed, log written; against a running version: shows the diff, changes nothing |
| Deploy, update | first deployment detected; healthy; the app reports the version; image by digest; history has both versions |
| Failure | broken version → exit 1, rolled back, the app reports the previous version, events in the log; a manifest the API rejects → exit 1, nothing changed |
| Promotion etc. | staging reuses dev's image (same digest, no rebuild); prod without `--yes` and terminal → 2, nothing created; with `--yes` → 3/3 ready; second deployment while the lock is held → 1; stale lock taken over and released |
| Signals | SIGTERM during the rollout → exit 143, rolled back, **within 15 s** (measured: 1 s) |
| Logs | no color codes; every kubectl command logged; no "Unexpected error" in any log |
| check-health.sh | image pull error → 1 with the reason; no pods → 1; no namespace → 3; usage → 2 |
| backup.sh | archive and checksum; checksum verifies; no Secrets; all three environments; **restore** after deleting the Deployment and Service → healthy, right version; retention keeps 2; nonexistent namespace → 1 |

**The tests can fail.** Two deliberate mutations in a copy of the scripts:

| Mutation | Before | After |
|---|---|---|
| ERR trap without the subshell guard (see below) | nothing failed | 1 failed: "no 'Unexpected error' in any log" (test added) |
| `run` executes in the foreground (no `&` + `wait`) | **nothing failed**: SIGTERM took 58 s, the test allowed < 60 s | 1 failed: the limit is 15 s now, well below the 60 s progress deadline |

**CI** ([run 49387373221](https://github.com/floehden/advent-of-devops/actions/runs/49387373221)):
green on the first run, all 81 tests on bash 5.3.9 (Ubuntu), job 3 min 27 s; SIGTERM handled in
under a second there too. Locally the same suite runs on bash 3.2.

The page's checklist:

| Check | Result |
|---|---|
| 1. `[ -x deploy.sh ]` | ✅ 0 |
| 2. `./deploy.sh --help` | ✅ |
| 3. `./deploy.sh invalid 1.0.0` | ✅ exit 2: `Unknown environment 'invalid' (configured: dev, prod, staging)` |
| 4. `./deploy.sh --dry-run dev 1.0.0` | ✅ no namespace, no image (tested) |
| 5. `[ -f logs/deploy-*.log ]` | ❌ as soon as there are two log files: `[: …: binary operator expected`, exit 2. A glob in `[ -f ]` only works for exactly one match. `test.sh` checks the newest file instead |
| 6. introduce an error | ✅ broken version, rejected manifest, bad config, missing tools, SIGTERM (tested) |

### What the tools found

- **bash 3.2 runs the ERR trap inside `$(...)` even when the caller checks the result.**
  `if digest=$(registry_digest …)` printed "Unexpected error" twice on the first run, for an image
  that simply wasn't in the registry yet. Reproduced in 6 lines: bash 3.2.57 fires the trap, bash
  5.3 doesn't; even `|| return 1` inside the function fires it on 3.2. The fix:
  `trap '[ "$BASH_SUBSHELL" -gt 0 ] || on_error …' ERR`. A real failure in a subshell still reaches
  the parent as an exit status, and the parent reports it (tested on both versions).
- **Bash defers traps until the foreground command ends.** SIGTERM during `kubectl rollout status`
  in the foreground: handled after 58 s, when the rollout hit its progress deadline. With
  `cmd & wait $!`: 1 s.
- **`kubectl rollout undo` restores only the pod template.** After rolling back from 1.2.0 to 1.1.0,
  the Deployment's own label still said `version: 1.2.0`, and the script would have reported that
  as the current version next time. It reads the version from the pod template now.
- **My placeholder guard caught my own comment.** The template's header said "every
  `__PLACEHOLDER__` is replaced", and the check for leftover placeholders stopped the first run.
- **Restoring a backup: I was wrong about what breaks.** I expected a leftover `resourceVersion` to
  make `kubectl apply` fail on a deleted object. Measured: both `apply` and `create` accept it.
  What does fail is a Service's `clusterIP`: next to the original, "provided IP is already
  allocated"; in a cluster with another Service range, "does not match the current range".
  A stale `resourceVersion` matters only when the object exists again by the time it's applied:
  restoring the reference's backup, a ReplicaSet that the Deployment had just recreated failed with
  "the object has been modified" (see the comparison). `backup.sh` removes both, and the other
  server-set fields.
- **The page's parallel example loses failures.** `deploy & … wait` with no arguments returns 0
  even when a job failed. `wait "$pid"` for each job returns its status:

  ```
  page's pattern: wait -> exit 0
  wait per pid -> 1
  ```

- **The page's `[ -f logs/deploy-*.log ]`** fails with more than one log (above).
- **BSD sed again** (as on Day 13): `\n` in a replacement doesn't work on macOS. The tests use perl.
- **perl interpolates `$(` in a replacement**: the config-injection test first wrote the wrong
  value into its test config. The test helper builds configs in bash now.

### Comparison with the reference solution

The page's solution is a `deploy.sh`, a `check-health.sh` and a `backup.sh`, plus an explanation of
strict mode, error handling, functions, logging and validation. I ran all three against the same
kind cluster and registry (`DOCKER_REGISTRY=localhost:5001`, built from [app/](app/)), with a
kubeconfig that only contains this cluster. One change: the safety check of my coding assistant
refused to run `rm -f "${BACKUP_DIR}"/*.yaml`, a removal through a variable; it ran as
`"${BACKUP_DIR:?}"/*.yaml`, which behaves the same here because `BACKUP_DIR` has a default.

**`deploy.sh`, measured:**

| Scenario | Reference | Mine |
|---|---|---|
| `./deploy.sh invalid 1.0.0` | exit 1, after checking Docker and the cluster (validation comes after the prerequisites) | exit 2, before anything else |
| first deployment to a new environment | ❌ `deployments.apps "myapp" not found`: it only runs `kubectl set image` on an existing Deployment. By then it has pushed the image and created the namespace. No `[ERROR]` line, only `[INFO] Cleaning up...` | creates it |
| `--dry-run` on a new environment | ❌ exit 1, `No pods are running`: the verification runs in dry-run mode too | exit 0, validated |
| update (after I created the Deployment by hand) | exit 0, "Deployment verified", although `[WARN] Health check failed`: the check is `wget` to port 3000 inside the container (the app listens on 8080, and distroless has no `wget`), and a failed health check is only a warning. `Ready pods: 2/2` for one replica: it counts pods in phase Running, including the old one that's shutting down. The app reports version `dev`: the version never reaches the build, and nothing checks it | digest of every pod and `/version` checked |
| broken version | ❌ exit 1 after 68 s, **no rollback**: dev stays on the broken template, with a crash-looping pod next to the old one | rolled back, exit 1 |
| SIGTERM during the rollout | ❌ exit 1, **57 s after the signal** (the foreground `kubectl rollout status` delays the trap), no rollback: dev stays on the new version | exit 143 within a second, rolled back |
| log file | 39 color escape sequences in one log; only the script's messages, not what docker and kubectl printed | no colors; every command with its output |

**The rollback is never called.** `rollback()` is defined (line 263) and nothing calls it: no step,
no trap. The page's target "Rollback on failure" is not met. Its `INT TERM` trap calls `error_exit`,
which exits with 1 and leaves the deployment as it is.

Other differences:

| | Reference | Mine |
|---|---|---|
| Cluster | the current kubectl context | `KUBE_CONTEXT` from the environment's config, always passed explicitly |
| Image reference | tag `:<version>`, plus a moving `<env>-latest` tag; `--skip-build` deploys a tag without checking that it exists | digest; an existing version is reused, never rebuilt |
| Configuration | environment variables; the explanation recommends `source config.env` | a parsed config file per environment (a `$(...)` in a value is rejected, tested) |
| Prod | no difference from dev | confirmation, `--yes` without a terminal |
| Parallel runs | nothing | lock per environment |
| Version format | `X.Y.Z` | semver incl. pre-releases, ≤ 63 characters |
| Colors | always (`echo -e`), also into the log file | terminal only; `NO_COLOR`, `FORCE_COLOR` |
| shellcheck | 7 warnings, among them 4× SC2155: `local x=$(cmd)` hides `cmd`'s failure, the strict-mode gap from [Key concepts](#strict-mode-and-where-it-stops-working) | clean |
| Tests | none | 81, CI on bash 5, locally on 3.2 |

**`check-health.sh`** works and has the page's output format. It doesn't distinguish a namespace
that doesn't exist from one without pods (both `Ready: 0/0`, exit 1), counts terminating pods,
and shows no reason for a pod that isn't ready (`Pending - Ready: false` for an image that can't
be pulled; mine adds `ImagePullBackOff`).

**`backup.sh`** has three problems:

- **It backs up every Secret in the cluster** into an unencrypted tar.gz. On the kind cluster:
  `bootstrap-token-abcdef` from `kube-system`, a token for joining nodes to the cluster. On a real
  cluster: every application password, token and TLS key.
- **It deletes every `*.yaml` in the backup directory**, not only its own files. A `notes.yaml` I
  put there was gone after the first run.
- **What it saves is hard to restore.** `kubectl get all --all-namespaces` is 41 objects in 7
  namespaces, among them 18 Pods and 9 ReplicaSets that Kubernetes creates by itself, all with
  `uid`, `resourceVersion`, `clusterIP`, `ownerReferences` and `status`. Applying its part for `dev`
  into an empty namespace: the Pods and ReplicaSets were created and then removed again by the
  garbage collector (their owners' uids no longer exist), one ReplicaSet failed with `Conflict: the
  object has been modified` (the Deployment had recreated it a moment earlier), and the Deployment
  came back as it was saved: the broken 3.3.0 version from the SIGTERM test, 0/1 ready.

Retention by age (`find -mtime +7 -delete`) also means: if backups stop working, a week later the
last good one is deleted. Mine keeps the newest N archives, whatever their age.

**What's good in it:** the structure is clear (one function per step, `main`, `usage` with
examples), the prerequisite check lists all missing tools at once, and `check-health.sh` with `jq`
is short and readable. The explanation of strict mode and `command || error_exit` is right, as far
as it goes: it doesn't mention that `set -e` is off inside functions called that way.

### Learnings

- **A deployment script's real job is the unhappy path.** The happy path is six commands. Most
  of the other 540 lines decide what happens when one of them fails, and put the environment back.
- **Make the rollback decision once, in the `EXIT` trap.** Then a failed step, a bug and a Ctrl+C
  all end the same way.
- **`set -e` is a safety net with holes**: off inside tested functions, hidden by `local x=$(…)`.
  Check exit codes explicitly where it matters.
- **Signals need `wait`.** A trap can't run while bash waits for a foreground command.
- **Verify what runs, not what you sent.** Digest on every pod, version from the app.
- **Test the tests.** The SIGTERM test passed with the bug in place, because its limit was looser
  than the bug. A mutation found it in one run.
- **bash 3.2 is still the bash on every Mac.** Test there, or require bash 5 explicitly.
- **A rollback function nobody calls is not a rollback.** The reference has one; only a test with
  a broken version shows that it never runs.

---

## Resources

- [GNU Bash manual: The Set Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html) (`-e`, `-E`, `pipefail`) and [Signals](https://www.gnu.org/software/bash/manual/html_node/Signals.html) (traps and foreground commands)
- [BashFAQ/105: Why doesn't set -e do what I expected?](https://mywiki.wooledge.org/BashFAQ/105)
- [ShellCheck](https://www.shellcheck.net/)
- [NO_COLOR](https://no-color.org/)
- [kind: Local Registry](https://kind.sigs.k8s.io/docs/user/local-registry/)
- [Kubernetes: Deployments, rolling back and progress deadline](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#rolling-back-a-deployment)
- [Semantic Versioning](https://semver.org/)
