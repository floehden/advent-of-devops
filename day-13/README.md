# Day 13 – Security Scan

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-13>
> **Difficulty:** Intermediate · **Topic:** Security

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Twelve days produced images, Terraform code and Kubernetes manifests. Today's job is to find
what's wrong with them before an attacker or an auditor does. There are three kinds of problems,
and each needs a different kind of tool:

- **Known vulnerabilities in what you ship:** OS packages, runtimes, libraries. A scanner lists
  what's in the image (a software bill of materials, SBOM) and looks every item up in advisory
  databases.
- **Misconfigurations in how you set things up:** a container running as root, a database open to
  the internet. A scanner applies rules to the Dockerfile, Terraform and manifests.
- **Secrets** in code or in images.

```text
                 ┌ image ────────── Trivy, Grype ──── vulnerabilities; ENV and USER in the image config
                 ├ package-lock ─── npm audit
security-scan.sh ┼ Dockerfile ───── hadolint, Trivy, Checkov
                 ├ terraform/ ───── tofu validate + tofu test, Trivy, Checkov
                 ├ k8s/ ─────────── kubeconform, Trivy, Checkov
                 └ everything ───── gitleaks (+ one custom rule), Trivy, Checkov ── secrets
                          │
                          ▼
   security-reports/  summary.md · JSON · SARIF (→ GitHub code scanning) · SBOM    exit 0 / 1 / 2
```

The page asks for scans, CI integration, fixes, a report and a remediation plan. The goal here is
also to **prove that the scanners catch what they claim**: every gate is shown failing on the
page's vulnerable sample, and mutation tests break the fixed code one thing at a time. That turned
out to be the most interesting part of the day: four times, a scanner reported a clean result for
something it had never looked at.

## Today's Challenge

### Description

Your containers and infrastructure code might have security vulnerabilities hiding in
dependencies, base images, or misconfigurations. Before these issues hit production, you need to
scan and fix them.

### Task

Scan container images and infrastructure code for security issues.

### Requirements

- Scan Docker images for vulnerabilities
- Scan Terraform/Kubernetes configs for misconfigurations
- Integrate scanning into CI/CD pipeline
- Fix identified critical issues
- Generate security reports

### Targets

- [x] No critical vulnerabilities in images
- [x] No high-severity misconfigurations
- [x] Automated scanning in CI/CD
- [x] Security report generated
- [x] Remediation plan documented ([REMEDIATION.md](REMEDIATION.md))

### Sample app (from the page)

A `Dockerfile` on `node:14` that runs as root with `API_KEY` and `DB_PASSWORD` in `ENV`, and a
`vulnerable.tf` with an S3 bucket without encryption, versioning or logging, a security group open
to the world on every TCP port, and a public, unencrypted PostgreSQL database with a hardcoded
password. Both are in [`vulnerable/`](vulnerable/), unchanged. The page doesn't show the app
or any Kubernetes manifest; [`vulnerable/server.js`](vulnerable/server.js),
[`package.json`](vulnerable/package.json) (express 4.17.1, lodash 4.17.15, versions of the
`node:14` era) and [`k8s/deployment.yaml`](vulnerable/k8s/deployment.yaml) are mine, written in the
same spirit.

### Result and validation (from the page)

`./security-scan.sh my-app:latest` runs four steps (image, Dockerfile, Terraform, Kubernetes) and
saves reports to `security-reports/`; its expected output says
`Found: 3 CRITICAL, 12 HIGH vulnerabilities`. The checklist:

1. `trivy image --exit-code 1 --severity CRITICAL my-app:latest` exits 0
2. `trivy config Dockerfile --severity HIGH,CRITICAL --exit-code 1` exits 0
3. `checkov -d ./terraform --check CRITICAL,HIGH` shows all passed
4. `grep -r "password\|api.key\|secret" --exclude-dir=.git .` is empty or only test values
5. `docker inspect my-app:latest | jq '.[0].Config.User'` isn't empty or root
6. `npm audit` shows 0 vulnerabilities

### Best practices (from the page)

Do: scan early in CI/CD, fail builds on critical vulnerabilities, scan regularly, keep
dependencies current, use minimal base images ("Alpine when possible"), run as non-root, scan IaC.
Don't: ignore warnings, hardcode secrets, use `:latest`, expose everything, skip updates.

---

## Key concepts

### How a vulnerability scanner works, and what it can't see

A scanner doesn't analyze code. It builds an inventory and looks it up:

1. **Inventory.** The package databases of the OS (`/lib/apk/db/installed`, `/var/lib/dpkg/status`),
   `package.json` files in `node_modules`, lock files, the build info compiled into Go and Rust
   binaries.
2. **Lookup.** Each package and version is compared with advisory databases: the distribution's own
   security tracker (Debian, Alpine), GitHub's advisory database for npm, NVD.

That explains every blind spot found today:

- **No package metadata, no finding.** `node:14` installs Node.js from a tarball, not as a Debian
  package. Trivy doesn't list it at all; Grype recognizes the binary by its content and reports 59
  vulnerabilities for Node.js 14.21.3.
- **Different databases, different answers.** Alpine's security database only lists
  vulnerabilities that already have a fix. Trivy, which reads it, reports 0 for the fixed image;
  Grype also uses other sources and reports 3 busybox CVEs that have no fix yet.
- **Packages, not code paths.** lodash 4.17.15 is "vulnerable", but `_.merge`, the only function
  the app calls, isn't affected (tested below). Scanners report the package either way; whether the
  vulnerable function is reachable is for a human to decide.
- **Deleted is gone, for the scanner.** Files removed in a later layer aren't in the image's final
  filesystem and aren't reported, even though their bytes still sit in a lower layer.

### How an IaC scanner works, and what it can't see

Trivy and Checkov parse HCL and YAML, evaluate as much as they can (variable defaults, locals,
local modules), and run rules against each resource. They never see what `tofu plan` would compute:

- **A value out of a conditional can come out as "unknown", and unknown passes.** The Day 7 module
  picks the bucket's encryption with `var.kms_key_arn == null ? "AES256" : "aws:kms"`. Written
  directly, `AES256` fails both scanners (CKV_AWS_145, AWS-0132 HIGH); through the module, both
  report PASS for a bucket that uses AES256.
- **What they can't read, they skip without saying so.** A module path that doesn't exist, a YAML
  file that doesn't parse: no error, exit code 0, the rest is reported as clean.

So the gates check validity first (`tofu validate`, kubeconform) and evaluated values second
(`tofu test` with a mocked provider), before the scanners' rules count.

### Secrets: why `ENV` is the worst place

`ENV` and `ARG` values are part of the image's metadata. `docker inspect` and `docker history`
show them in every copy of the image, in every registry it was pushed to, without the Dockerfile.
Deleting the line doesn't help the images that already exist, so a leaked secret has to be
rotated, not just removed.

Environment variables at runtime are better but not good: they're inherited by every child
process, show up in `docker inspect`, crash reports and debug endpoints. A file from a mounted
Secret has permissions, isn't inherited, and Kubernetes updates it in place when the Secret
changes. Checkov's CKV_K8S_35 asks for exactly that.

### Gates and exceptions

A gate is what fails the build. A gate on something nobody can fix gets switched off, so the gates
here are: no CRITICAL at all, no HIGH **that has a fix**, no HIGH/CRITICAL misconfiguration, no
secret. HIGH without a fix is reported and tracked ([REMEDIATION.md](REMEDIATION.md)), and the
weekly scan fails as soon as a fix appears. An accepted finding is skipped in the code, next to the
resource, with the reason, so the decision is visible in review.

## Where our setup differs from the page

| Topic | Page | Here | Why |
|---|---|---|---|
| Scanners | Trivy, Checkov | Trivy and Checkov, plus Grype, hadolint, gitleaks, npm audit, kubeconform, `tofu validate` and `tofu test` | each one missed something another one found ([experiments](#experiments)) |
| Steps | image, Dockerfile, Terraform, Kubernetes | plus dependencies and secrets | the page's checklist has `npm audit` and a secrets grep, its script doesn't |
| Checkov gate | `--check CRITICAL,HIGH` | every failed check fails, accepted ones are skipped in the code | without a Prisma Cloud API key Checkov has no severities: the filter selects **no check** and reports success |
| Expected numbers | 3 CRITICAL, 12 HIGH | 24 CRITICAL, 592 HIGH (Trivy) | measured; `node:14` is Debian 10, end of life |
| Secrets check | `grep -r "password\|api.key\|secret"` | gitleaks with one custom rule, Trivy, Checkov | the grep prints 102 lines in this repository, nearly all of them documentation and variable names |
| Image tag | `my-app:latest` | `day13-fixed:1.0.0` | the page's own "don't use :latest" |
| Kubernetes manifests | scanned, none given | a vulnerable and a fixed set | something to scan and to fix |
| Reports | `security-reports/` | `summary.md` with every gate, JSON, SARIF, a CycloneDX SBOM; in CI as artifact, job summary and code scanning alerts | |
| Regular scans | "schedule periodic scans" | weekly in CI | new CVEs appear without a code change |

## Tools

| Tool | Version | Used for |
|---|---|---|
| Trivy | 0.77.0 | image vulnerabilities, image config, misconfigurations (Dockerfile, Terraform, Kubernetes), secrets, SBOM, SARIF |
| Grype | 0.122.1 (container) | second vulnerability database; recognizes binaries without package metadata |
| Checkov | 3.4.14 (pipx in CI, uvx locally) | misconfigurations (Dockerfile, Terraform, Kubernetes), secrets |
| hadolint | 2.16.1 (container) | Dockerfile lint |
| gitleaks | 8.30.1 (container) | secrets, with [one extra rule](.gitleaks.toml) |
| npm audit | npm 11 | advisories for the lock file |
| OpenTofu | 1.13.11 | `validate`, and `test` with a mocked AWS provider |
| kubeconform | 0.8.0 | manifests valid for Kubernetes 1.37 |
| Node.js | 26.15.1 (Alpine 3.25) | the fixed image |
| shellcheck | 0.12.0 local, 0.11.0 CI | the scripts |

## How to verify

```bash
cd day-13

# Everything: builds both images, scans both, page checklist, runtime, mutation tests (~3–4 min)
./test.sh

# The scan by hand
docker build -t day13-fixed:1.0.0 fixed
./security-scan.sh --dir fixed day13-fixed:1.0.0               # exit 0
cat security-reports/summary.md

docker build -t day13-vulnerable:1.0.0 vulnerable
./security-scan.sh --dir vulnerable --out security-reports/vulnerable day13-vulnerable:1.0.0   # exit 1

# Only some steps, no image
./security-scan.sh --dir fixed --steps terraform,k8s
```

Needs Docker, Trivy, jq, OpenTofu, kubeconform, kubectl, npm, and Checkov (or `uvx`/`pipx` to run
it). Grype, hadolint and gitleaks run as containers.

## My solution

### Files

```text
day-13/
├── security-scan.sh          # the scan: 6 steps, gates, reports
├── test.sh                   # 43 tests incl. the page's checklist and mutation tests
├── REMEDIATION.md            # findings, fixes, open items, policy
├── .gitleaks.toml            # default rules + literal secrets in Kubernetes env
├── vulnerable/               # the page's sample (unchanged) + app and manifest in its spirit
│   ├── Dockerfile  server.js  package.json  package-lock.json
│   ├── terraform/vulnerable.tf
│   └── k8s/deployment.yaml
└── fixed/
    ├── Dockerfile  .dockerignore  server.js  package.json  package-lock.json
    ├── terraform/            # main.tf (uses the Day 7 module), variables, outputs, tests/
    └── k8s/                  # namespace (Pod Security restricted), deployment, service,
                              # network policies, kustomization
```

### How it works

`security-scan.sh [--dir DIR] [--out DIR] [--steps LIST] [IMAGE]` runs up to six steps and records
one row per tool:

| Step | Tools | Gate |
|---|---|---|
| image | Trivy (vulnerabilities, plus misconfigurations and secrets in the image config), Grype | no CRITICAL; no HIGH with a fix (Trivy); no HIGH/CRITICAL in the image config |
| deps | npm audit on the lock file | no high/critical |
| dockerfile | hadolint, Trivy, Checkov | no warning; no HIGH/CRITICAL; no failed check |
| terraform | `tofu validate`, `tofu test`, Trivy, Checkov | valid; tests pass; no HIGH/CRITICAL; no failed check |
| k8s | kubeconform, Trivy, Checkov | valid and > 0 resources; no HIGH/CRITICAL; no failed check |
| secrets | gitleaks, Trivy, Checkov | nothing found |

Exit code 0 means every gate passed, 1 a gate failed, **2 a tool failed**: a crashed or missing
scanner must not look like a clean result. Two more guards for the same reason: Trivy has to have
evaluated at least one check, and Checkov must have an entry for each framework it was asked to
scan.

Reports in `--out` (default `security-reports/`): `summary.md` (every row, then the findings that
fail a gate, up to 10 per tool), the JSON of every tool, SARIF for Trivy and Checkov, a CycloneDX
SBOM of the image, and the logs of `tofu validate`/`test`.

CI ([workflow](../.github/workflows/day-13-security-scan.yml)) runs `test.sh` on every push, PR
and every Monday, puts both summaries into the job summary, uploads all reports as an artifact,
and sends the fixed code's SARIF files to GitHub code scanning.

### Design decisions

- **Base image: `node:26-alpine` with npm removed.** Measured on five candidates (table in
  [Experiments](#experiments)): all 22 HIGH findings of `node:26-alpine` are in npm's own bundled
  dependencies, and the app doesn't need npm at runtime. Pinned by version and digest; the `FROM`
  is written out twice instead of an `ARG`, because Checkov can't read the tag through `${ARG}`.
  Since 21 December the runtime stage also runs `apk upgrade`: Alpine's fixes reach its package
  repository days before the image is rebuilt (see [Results](#results)).
- **UID 10001, numeric.** Kubernetes' `runAsNonRoot` can only verify a numeric user (Day 8), and
  above 10000 it can't collide with a user on the host.
- **Two vulnerability scanners.** Grype sees the Node.js binary and unfixed Alpine CVEs, Trivy has
  the image config checks and SBOM/SARIF output. Both gate on CRITICAL; only Trivy gates on
  fixable HIGH, because Grype's unfixed HIGH can't be fixed by anyone today.
- **Validate before scanning.** `tofu validate` and kubeconform are gates, because the scanners skip
  what they can't parse or resolve and report the rest as clean.
- **`tofu test` for evaluated values.** Eight assertions on the plan (with a mocked AWS provider,
  offline): KMS on the data bucket, the database private, encrypted, without a password in the
  config, TLS required; HTTPS-only ingress; and two runs that must reject `0.0.0.0/0` and `::/0`.
- **The S3 part is the Day 7 module.** One module call gives the data bucket SSE-KMS, versioning,
  all public access blocks, disabled ACLs, an HTTPS-only policy and access logging into a second
  bucket made with the same module.
- **No password anywhere.** `manage_master_user_password` lets RDS generate the master password into
  Secrets Manager. A `sensitive` variable would still put it into the state in plain text.
- **Secrets as files.** The app reads `API_KEY_FILE`; the Deployment mounts a Secret read-only with
  `fsGroup`, so UID 10001 can read it.
- **Checkov without severities.** Without an API key, every failed check fails the gate, and the
  accepted ones are skipped next to the resource with their reason (9 in total, listed in
  [REMEDIATION.md](REMEDIATION.md)).
- **One custom gitleaks rule** for literal secrets in Kubernetes env values, a gap no scanner
  covered ([experiments](#experiments)). Values starting with `/` are paths and don't match.
- **Code scanning gets the fixed code's results only.** The vulnerable sample would fill the
  Security tab with hundreds of alerts for code that never runs.

### Results

`./security-scan.sh --dir fixed day13-fixed:1.0.0` (about 30 s):

| Step | Tool | Findings | Gate | Result |
|---|---|---|---|---|
| image | Trivy | C0 H0 M0 L0; 0 HIGH with a fix; OS: alpine 3.25.1 | no CRITICAL, no fixable HIGH | ✅ pass |
| image | Trivy config | 0 HIGH/CRITICAL in the image config (ENV, USER) and files | none | ✅ pass |
| image | Grype | C0 H9 M0 L0; 9 HIGH without a fix | no CRITICAL | ✅ pass |
| deps | npm audit | C0 H0 M0 L0 | no high/critical | ✅ pass |
| dockerfile | hadolint | 0 errors, 0 warnings, 0 info | no warning/error | ✅ pass |
| dockerfile | Trivy | C0 H0 M0 L0 (27 checks evaluated) | no HIGH/CRITICAL | ✅ pass |
| dockerfile | Checkov | 0 failed, 48 passed, 0 skipped (1 resources) | no failed check | ✅ pass |
| terraform | tofu validate | valid | valid | ✅ pass |
| terraform | tofu test | 3 passed, 0 failed | all pass | ✅ pass |
| terraform | Trivy | C0 H0 M0 L0 (91 checks evaluated) | no HIGH/CRITICAL | ✅ pass |
| terraform | Checkov | 0 failed, 78 passed, 7 skipped (28 resources) | no failed check | ✅ pass |
| k8s | kubeconform | 5 valid, 0 invalid, 0 errors, 0 skipped (Kubernetes 1.37) | valid, > 0 resources | ✅ pass |
| k8s | Trivy | C0 H0 M0 L0 (282 checks evaluated) | no HIGH/CRITICAL | ✅ pass |
| k8s | Checkov | 0 failed, 88 passed, 2 skipped (6 resources) | no failed check | ✅ pass |
| secrets | gitleaks | 0 found | none | ✅ pass |
| secrets | Trivy | 0 found | none | ✅ pass |
| secrets | Checkov | 0 found | none | ✅ pass |

`./security-scan.sh --dir vulnerable day13-vulnerable:1.0.0` (about 70 s, exit 1):

| Step | Tool | Findings | Gate | Result |
|---|---|---|---|---|
| image | Trivy | C24 H592 M742 L128; 463 HIGH with a fix; OS: debian 10.13, END OF LIFE | no CRITICAL, no fixable HIGH | ❌ fail |
| image | Trivy config | 3 HIGH/CRITICAL in the image config (ENV, USER) and files | none | ❌ fail |
| image | Grype | C25 H490 M505 L1053; 154 HIGH without a fix | no CRITICAL | ❌ fail |
| deps | npm audit | C0 H5 M0 L3 | no high/critical | ❌ fail |
| dockerfile | hadolint | 0 errors, 2 warnings, 0 info | no warning/error | ❌ fail |
| dockerfile | Trivy | C2 H1 M0 L1 (28 checks evaluated) | no HIGH/CRITICAL | ❌ fail |
| dockerfile | Checkov | 2 failed, 33 passed, 0 skipped (1 resources) | no failed check | ❌ fail |
| terraform | tofu validate | valid | valid | ✅ pass |
| terraform | tofu test | no tests/*.tftest.hcl | - | – skipped |
| terraform | Trivy | C0 H8 M4 L5 (90 checks evaluated) | no HIGH/CRITICAL | ❌ fail |
| terraform | Checkov | 23 failed, 11 passed, 0 skipped (3 resources) | no failed check | ❌ fail |
| k8s | kubeconform | 2 valid, 0 invalid, 0 errors, 0 skipped (Kubernetes 1.37) | valid, > 0 resources | ✅ pass |
| k8s | Trivy | C0 H3 M4 L11 (101 checks evaluated) | no HIGH/CRITICAL | ❌ fail |
| k8s | Checkov | 21 failed, 69 passed, 0 skipped (3 resources) | no failed check | ❌ fail |
| secrets | gitleaks | 3 found | none | ❌ fail |
| secrets | Trivy | 0 found | none | ✅ pass |
| secrets | Checkov | 3 failed, 0 passed, 0 skipped (3 resources) | no failed check | ❌ fail |

The summary goes on with the findings that fail a gate, up to 10 per tool (`… and 480 more` for
Trivy on the image). Among the first: CVE-2024-32002 in git (CRITICAL; Debian 10 shipped the
fix before its support ended, but the `node:14` image was never rebuilt with it), CVE-2026-111497 in the Node.js 14 binary (Grype only), and
all five high advisories of express 4.17.1 and lodash 4.17.15.

`./test.sh` (43 tests, about 4 minutes):

```text
Build
  PASS fixed image builds
  PASS vulnerable image builds (the page's Dockerfile, unchanged)
Scan: fixed
  PASS exit 0, all gates passed
  PASS no row failed or errored
  PASS image: Trivy and Grype gates pass
  PASS Grype: no CRITICAL; its HIGH findings have no fix yet (busybox)
  PASS SBOM lists express 5.3.0
  PASS tofu test: 3 passed
  PASS Checkov evaluated the Day 7 module's resources too (28 resources)
  PASS SARIF reports for code scanning
  PASS SARIF: the 9 skipped Checkov checks aren't results (code scanning would open alerts)
Scan: vulnerable
  PASS exit 1, gates failed
  PASS image: 24 CRITICAL vulnerabilities (the page's output says 3)
  PASS image: Debian 10 is end of life
  PASS image config alone shows both ENV secrets (DS-0031): no Dockerfile needed
  PASS COPY . . without .dockerignore put the Dockerfile and the Terraform code into the image
  PASS node 14.21.3 itself (a binary, not a package): Grype 59 vulnerabilities, Trivy 0
  PASS npm audit: 5 high (express 4.17.1 and lodash 4.17.15)
  PASS Terraform: world-open security group and public database (Trivy)
  PASS Terraform: hardcoded password found by gitleaks and Checkov, not by Trivy's secret scan
  PASS SARIF: file paths relative to the repository root (day-13/vulnerable/...)
  PASS Kubernetes: literal secrets in env found only by the custom gitleaks rule
The page's validation commands
  PASS 1. trivy image --exit-code 1 --severity CRITICAL: exit 0 for the fixed image
  PASS    ... and exit 1 for the vulnerable one
  PASS 2. trivy config Dockerfile --severity HIGH,CRITICAL --exit-code 1: exit 0
  PASS 3. checkov --check CRITICAL,HIGH: 0 checks run, exit 0, even on the vulnerable Terraform
  PASS 4. no secret in the fixed code (gitleaks with the custom rule, Trivy, Checkov)
  PASS 5. docker inspect: User is 10001:10001
  PASS    ... and empty for the vulnerable image (root)
  PASS 6. npm audit: 0 vulnerabilities
The fixed image at runtime
  PASS starts with a read-only root filesystem and no capabilities: /health
  PASS runs as uid 10001
  PASS npm isn't in the image
  PASS API key from a file: 401 without it, 200 with it
  PASS "__proto__" in the request body is ignored
  PASS docker stop: exits 0 within 2 s (SIGTERM handled)
Mutation tests: break one thing, the matching gate must fail
  PASS ENV API_KEY=... in the Dockerfile: Trivy (DS-0031) and hadolint (DL3064) fail
  PASS publicly_accessible = true: Trivy, Checkov and tofu test fail
  PASS data bucket without its KMS key: only tofu test notices (Trivy and Checkov pass)
  PASS module path that doesn't exist: tofu validate fails, Trivy and Checkov skip the module and pass
  PASS invalid YAML in the deployment: kubeconform fails, Trivy and Checkov skip the file and pass
  PASS privileged: true: Trivy and Checkov fail
  PASS a literal DB_PASSWORD in the env: only the custom gitleaks rule fails

All 43 tests passed.
```

**CI** ([run 48420341368](https://github.com/floehden/advent-of-devops/actions/runs/48420341368)):
green, all 43 tests, 5 min 10 s for the job (4 min of it `test.sh`: two image builds, three image
scans, seven mutation scans). The reports are in the job summary and the artifact, and code
scanning shows no open alerts for the fixed code. It took three runs: the first failed on
`Config.User` being `null` on the runner, the second was green but opened 9 code scanning alerts
for the documented Checkov skips; the third closed them as fixed (see
[What the tools found](#what-the-tools-found)).

**The weekly scan, 21 December** ([run 50805284573](https://github.com/floehden/advent-of-devops/actions/runs/50805284573)):
failed, as the gate is meant to. Trivy found CVE-2026-124747 (HIGH) in busybox, busybox-binsh and
ssl_client 1.38.0-r9, fixed in 1.38.0-r12. The fix was already in Alpine's repository (r13), but
no image had it yet: not the pinned `node:26.15.0-alpine3.25`, not the newer
`node:26.15.1-alpine3.25`, not `alpine:3.25` itself. The fix: the newer base, pinned by digest, and
`apk upgrade --no-cache` in the runtime stage. Afterwards Trivy and Grype find 0 vulnerabilities,
and `test.sh` passes 43 of 43. The page's Dockerfile had `apk upgrade` from the start; I had
dropped it for a fully pinned build, and the pin alone can't take a fix the image doesn't have.

### Experiments

| Experiment | Result |
|---|---|
| The page's expected output vs. the page's Dockerfile | "3 CRITICAL, 12 HIGH": **24 CRITICAL, 592 HIGH**, 1,490 vulnerabilities in total (Trivy). Debian 10.13, marked end of life |
| `checkov -d terraform --check CRITICAL,HIGH` on the vulnerable Terraform (validation step 3) | `passed: 0, failed: 0`, exit 0. The only hint, in the log: *Filtering checks by severity is only possible with an API key*. The page's check can't fail |
| The page's secrets grep (validation step 4) on this repository | 102 lines: READMEs, variable names, comments. Unusable as a check |
| `docker stop` | vulnerable: 10.2 s, exit 137 (`SIGKILL`: Node as PID 1 ignores SIGTERM); fixed: 0.1 s, exit 0 |
| lodash 4.17.15: `_.merge({}, JSON.parse('{"__proto__":{"p":1}}'))` vs. `_.zipObjectDeep(["__proto__.z"], [1])` | `merge` doesn't pollute (fixed in 4.17.11), `zipObjectDeep` does (CVE-2020-8203). The scanners report the package either way |
| `COPY . .` without `.dockerignore`, after the scan had run `tofu init` in `vulnerable/terraform` | the image grew from 864 MB to **1.63 GB**: the 770 MB AWS provider binary went into `/app/terraform/.terraform`, and Trivy scanned it as one more target. The scan now gives OpenTofu a working directory outside the scanned code (`TF_DATA_DIR`) and deletes it afterwards |
| `node:14` image, Node.js 14.21.3 itself | Trivy: not listed (tarball, no package metadata). Grype: 59 vulnerabilities, 2 of them CRITICAL |

Base images for the fixed app (same app and dependencies, five runtime images):

| Runtime image | Size | Trivy | Grype |
|---|---|---|---|
| `node:26-alpine` | 183 MB | 22 HIGH, 6 MEDIUM (all HIGH in npm's dependencies) | 31 HIGH, 6 MEDIUM |
| **`node:26-alpine`, npm removed** | 183 MB | **0** | 9 HIGH (3 busybox CVEs, no fix) |
| `node:26-slim` | 285 MB | 71 HIGH, 76 MEDIUM, 73 LOW | 84 HIGH, 69 MEDIUM |
| `gcr.io/distroless/nodejs26-debian13` | 194 MB | 1 HIGH (glibc; the fix exists, the image wasn't rebuilt yet), 36 MEDIUM | 14 HIGH (mostly "won't fix") |
| `cgr.dev/chainguard/node` | 178 MB | 0 | 21 HIGH (npm's bundled `tar`) |

Removing npm doesn't make the image smaller (its bytes stay in the base layer), but the vulnerable
code is no longer in the filesystem, so it can't run and isn't reported. No image is clean in both
scanners.

Which detector finds which secret:

| Secret | Trivy secret scan | Trivy config | gitleaks (defaults) | gitleaks + rule | Checkov | hadolint |
|---|---|---|---|---|---|---|
| `ENV API_KEY`, `ENV DB_PASSWORD` in the Dockerfile | – | ✅ DS-0031 CRITICAL | – | – | ✅ CKV_SECRET_6 | ✅ DL3064 (warning) |
| The same, in the built image only (no Dockerfile) | – | ✅ DS-0031 (image config) | – | – | – | – |
| `password = "password123"` in Terraform | – | – | ✅ hashicorp-tf-password | ✅ | ✅ CKV_SECRET_6 | – |
| `value: "password123"` in a Kubernetes env | – | – | – | ✅ k8s-env-literal-secret | – | – |

Checkov's only rule about secrets in Kubernetes env (CKV_K8S_35, "prefer secrets as files")
fails the manifest that uses `secretKeyRef` and passes the one with the literal password.

### What the tools found

- **Four clean results for things nobody looked at.** Each one would have been a green build:
  - Trivy and Checkov skip a **module path that doesn't exist**: exit 0, no message.
  - A skip reason in a Kubernetes annotation contained `reasons: Checkov`, a colon followed by a
    space: **invalid YAML**. Trivy exited 0 without a word, Checkov silently left the file out and
    reported the three others as passed.
  - **Checkov crashed** on a skip reason containing `=` (`ValueError: too many values to unpack`:
    it splits the annotation on every `=`). The `grep` I had piped its output through hid the
    traceback, and the result looked clean.
  - **The data bucket without its KMS key** passes both scanners (the module conditional above).

  All four are mutation tests now, and the script guards against them: tool errors exit 2,
  `tofu validate` and kubeconform gate before the scanners, Trivy must have evaluated checks,
  Checkov must have an entry per framework.
- **The scan changed what it scanned.** `tofu init` in the scanned directory put a 770 MB provider
  next to the code, and the page's `COPY . .` copied it into the next image.
- **`command -v checkov` found my wrapper function**, also called `checkov`, and the wrapper
  called itself: the same mistake as on Day 11. Every Checkov row said "crashed", and the script
  exited 2 instead of reporting a clean result, which is what the error path is for. `type -P`
  only finds binaries.
- **A `grep` without a match ended the script** in a failure branch (`set -o pipefail`), so a
  failed `tofu test` produced no summary at all. Found by the mutation tests.
- **The summary hid most of the findings.** It listed the first 50; on the vulnerable scan that
  was 50 image vulnerabilities and nothing about Terraform or Kubernetes. Now up to 10 per tool.
- **CKV_DOCKER_7 "no version tag"** for `FROM ${NODE_IMAGE}`: Checkov doesn't resolve `ARG`s.
  Written out, it passes.
- **Fixed false positive in my own gitleaks rule**: `API_KEY_FILE: /run/secrets/app/api-key`
  matched. Values starting with `/` are excluded.
- **First CI run: one test failed, only on the runner.** For an image without `USER`,
  `docker inspect | jq -r '.[0].Config.User'` prints an empty line with Docker Desktop and `null`
  with the Docker on GitHub's runners (the field is missing). The page's validation step 5 has the
  same problem. `// ""` handles both.
- **Code scanning opened 9 alerts for documented exceptions.** Checkov writes skipped checks into
  its SARIF with a `suppressions` entry and the reason, which is correct SARIF; GitHub opened an
  alert for each one anyway. Its paths were also wrong for GitHub (`fixed/terraform/main.tf`
  instead of `day-13/fixed/terraform/main.tf`; Trivy writes them relative to the scanned
  directory). The script now drops suppressed results from the SARIF files and rewrites every
  path relative to the repository root; the skips stay visible in `checkov.json` and the summary.
- **BSD sed doesn't understand `\n` in a replacement**, which broke a mutation test on macOS; the
  edits use perl now.

### Comparison with the reference solution

The reference has a fixed Dockerfile, a `secure.tf`, a GitHub Actions workflow with four jobs and
a `security-scan.sh`. I ran all of it: the script on the page's vulnerable files and on the
reference's own fixed files, the Dockerfile with the page's app and with mine, and `secure.tf`
through `tofu validate`, Trivy and Checkov.

**The script gates on one thing.** Only CRITICAL image vulnerabilities decide the exit code. The
Dockerfile and Kubernetes results are written to files and never read, and Checkov runs with
`|| true`:

| Input | Reference script | Mine |
|---|---|---|
| The page's vulnerable files | exit 1, from the image's 24 CRITICAL. The Dockerfile scan finds 2 CRITICAL (the ENV secrets) and prints `✓ Dockerfile scan complete` | exit 1, 14 of 17 checks fail |
| The reference's own fixed files | **`PASSED`, exit 0**, although `secure.tf` doesn't validate, has a Trivy CRITICAL and fails 14 Checkov checks | – |
| Secrets | not scanned (Trivy's default secret rules on the image only) | three detectors |

`checkov --output-file` isn't a Checkov option: argparse accepts it as an abbreviation of
`--output-file-path`, so `security-reports/terraform-scan.json` is a directory with
`results_json.json` in it.

**The Dockerfile:**

| | Reference | Mine |
|---|---|---|
| Base | `node:24-alpine`, tag only, `apk upgrade` at build time | `node:26.15.1-alpine3.25` pinned by digest, `apk upgrade` at build time since a weekly scan found a fix the image didn't have yet |
| npm in the image | kept: **22 HIGH** (all in npm's bundled packages), passes the CRITICAL-only gate | removed: 0 |
| `RUN npm audit fix` | with the page's app (express 4.17.1): **the build fails** (exit 1, 5 high it can't fix without `--force`). With fixed dependencies it works, but changes the lock file at build time, so the image isn't what was tested | dependencies fixed in the lock file, `npm ci` from it |
| `npm ci --only=production` | works, with `npm warn config only Use --omit=dev` | `--omit=dev --ignore-scripts` |
| Code ownership | `COPY --chown=node:node . .`: the app can overwrite its own code | root-owned, read-only for UID 10001 |
| Build context | no `.dockerignore`: the Dockerfile ends up in the image (checked), and `RUN rm -rf .git/` after the `COPY` leaves it in the layer below | allowlist `.dockerignore` |
| Health check | `node healthcheck.js`, a file that doesn't exist: **`unhealthy` after 65 s** while the app answers `/health` | `wget` on `/health` |

**`secure.tf`:**

- **Doesn't validate:** `aws_s3_bucket.logs` and `aws_kms_key.rds` are referenced, never declared
  (`Reference to undeclared resource`, twice).
- **Fails the page's own target** "no high-severity misconfigurations": Trivy finds AWS-0104
  (CRITICAL, egress to `0.0.0.0/0` on all protocols, under the comment `# Egress restricted`) and
  AWS-0132 (HIGH, AES256 instead of a customer-managed key). Checkov: 14 failed of 38.
- HTTP and HTTPS from `0.0.0.0/0` directly on the web security group; no subnet group or security
  group for the database, so it lands in the default VPC with the default security group.
- `# Enable enhanced monitoring` above `enabled_cloudwatch_logs_exports`: that's log export.
  Enhanced monitoring is `monitoring_interval` with a role (CKV_AWS_118 fails).
- Good: `manage_master_user_password`, `storage_encrypted` with a KMS key, deletion protection,
  backups, the public access block. The same choices as mine, which adds TLS enforcement, IAM
  authentication, Multi-AZ, Performance Insights, network rules by security group and tests.

**The workflow** has the right shape: SARIF to code scanning, a weekly schedule, `npm audit
--audit-level=high`, a gate on CRITICAL image vulnerabilities. But the Trivy config job has no
`exit-code` and can never fail, while the Checkov job (`soft_fail: false`, no API key) would fail
on the reference's own Terraform. Actions are referenced by tag (`@v0.36.0`, `@v4`), which can be
moved; the workflows in this repository pin them by commit SHA.

**The page's checklist** has two checks that don't work as written: `checkov --check CRITICAL,HIGH`
selects no check without an API key and passes the vulnerable Terraform, and the secrets grep
matches every README and variable name (102 lines here).

**What the reference gets right:** the right tools in the right order, `--ignore-unfixed` (the
same idea as my "no fixable HIGH" gate), the RDS-managed password, SARIF upload and scheduled
scans. What it misses shows up only when it runs: a Dockerfile that doesn't build with the page's
app and a health check that can't pass, Terraform that doesn't validate, and a script that reports
`PASSED` for all of it.

### Learnings

- **A clean scan means nothing until you've seen it fail.** Four times today a scanner reported
  success for input it never read: a missing module, an invalid YAML file, a crash, a value hidden
  in a conditional. Mutation tests found all four.
- **Validate before you scan.** `tofu validate` and kubeconform catch exactly what the scanners
  skip silently.
- **No scanner sees everything.** Trivy misses the Node.js binary and unfixed Alpine CVEs, Grype
  misses the image config, Checkov and Trivy miss literal secrets in manifests. Two vulnerability
  scanners and three secret detectors aren't redundancy; each one covers a different gap.
- **Gate on what can be fixed.** "No HIGH" fails on busybox CVEs nobody can fix today, and a gate
  that can't pass gets disabled. "No fixable HIGH", plus a weekly scan, fails the moment a fix
  ships. On 21 December it did, for busybox.
- **A pinned digest can't take a fix the image doesn't have.** Alpine's package repository had the
  busybox fix days before any image did. Pin the base, and still upgrade the OS packages at build
  time.
- **Most findings come from what you don't need.** npm in the runtime image: 22 HIGH. lodash for
  one `merge`: 2 HIGH. A Terraform directory in the image: everything in it. Removing beats
  patching.
- **Secrets in an image are leaked, not misplaced.** The image config shows them to anyone who can
  pull it. Rotate, then remove.
- **Severity filters are only as good as the severities.** Checkov without an API key has none,
  and `--check HIGH` turns into "check nothing".

## Resources

- [Trivy: scanners and targets](https://trivy.dev/latest/docs/)
- [Trivy: image config scanning](https://trivy.dev/latest/docs/target/container_image/#container-image-metadata)
- [Grype](https://github.com/anchore/grype)
- [Checkov: suppressing and skipping policies](https://www.checkov.io/2.Basics/Suppressing%20and%20Skipping%20Policies.html)
- [hadolint rules](https://github.com/hadolint/hadolint#rules)
- [gitleaks: configuration](https://github.com/gitleaks/gitleaks#configuration)
- [OpenTofu: tests with mocked providers](https://opentofu.org/docs/cli/commands/test/)
- [Amazon RDS: password management with Secrets Manager](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-secrets-manager.html)
- [Kubernetes: Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
- [Kubernetes: distribute credentials securely using Secrets](https://kubernetes.io/docs/tasks/inject-data-application/distribute-credentials-secure/)
- [GitHub: uploading a SARIF file](https://docs.github.com/en/code-security/code-scanning/integrating-with-code-scanning/uploading-a-sarif-file-to-github)
- [Node.js release schedule](https://nodejs.org/en/about/previous-releases)
