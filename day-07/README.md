# Day 07 – Improve the Terraform Module

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-7>
> **Difficulty:** Advanced · **Topic:** Infrastructure as Code (Terraform, Testing, Documentation, CI/CD)

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

On Day 6 we wrote a module that **works**. Today it should become a module **other people can
use without asking us**. That means three things:

1. **Documentation that can't go stale.** Input and output tables are generated from the code.
2. **Standards checked before a commit is created.** Pre-commit hooks run locally.
3. **The same checks again in CI.** A pull request can't merge a module that doesn't format,
   validate, lint, test or pass the security scan.

The page has a maturity ladder that sums it up well: *Basic* = working code, *Good* = docs and
examples, *Better* = validation and formatting, *Best* = CI/CD, testing and security scans. On
Day 6 we were somewhere between *Good* and *Better*. Today the goal is *Best*.

[`terraform-aws-s3-bucket/`](terraform-aws-s3-bucket/) starts as a copy of the Day 6 module.
[`../day-06/`](../day-06/) stays as the "before" snapshot, so `diff -r` shows exactly what Day 7
added.

## Today's Challenge

### Scenario

The S3 module from Day 6 works, but it has no comprehensive documentation, no automated tests and
no CI/CD integration. Make it production-ready and shareable.

### Task

Add documentation, testing and automation to the module.

### Requirements

- [x] Comprehensive README with examples
- [x] Automated validation in CI/CD
- [x] Input/output documentation
- [x] Multiple usage examples
- [x] Pre-commit hooks

### Success targets

- [x] Complete README.md with all module details
- [x] CI/CD pipeline validates the module
- [x] Pre-commit hooks enforce standards
- [x] Multiple example configurations
- [x] Auto-generated documentation

### Validation checklist (from the page)

- [x] `pre-commit run --all-files` passes
- [x] CI pipeline is configured
- [x] `terraform-docs` produces no diff in the README
- [x] All examples validate
- [x] Checkov shows no HIGH/CRITICAL findings
- [x] `terraform fmt -check -recursive` passes

### Expected result (from the page)

Locally, `pre-commit run --all-files` should show every hook passing:

```text
Terraform format...........Passed
Terraform validate.........Passed
Terraform docs.............Passed
TFLint.....................Passed
Checkov....................Passed
```

In CI, five green jobs:

```text
✓ Terraform Validate  (15s)
✓ TFLint             (12s)
✓ Security Scan      (23s)
✓ Documentation      (8s)
✓ Validate Examples  (45s)
```

The generated part of the README always shows the current inputs and outputs, version
requirements and providers.

### Best practices (from the page)

| ✅ Do | ❌ Don't |
|---|---|
| **Automate everything:** CI/CD for all checks | **Skip testing:** quality suffers |
| **Generate documentation:** keep docs in sync | **Write docs manually:** they'll drift |
| **Use pre-commit hooks:** catch issues early | **Ignore security:** scan regularly |
| **Security scan:** find vulnerabilities | **Forget examples:** users need them |
| **Multiple examples:** show various use cases | **Skip formatting:** consistency matters |
| **Version semantically:** clear version progression | |

### Expected structure (from the page)

```text
terraform-aws-s3-bucket/
├── .github/workflows/
│   ├── validate.yml
│   └── release.yml
├── .pre-commit-config.yaml
├── .terraform-docs.yml
├── examples/
│   ├── basic/
│   ├── with-lifecycle/
│   ├── encrypted/
│   └── complete/
├── test/
│   └── module_test.go
├── main.tf  variables.tf  outputs.tf  versions.tf
├── README.md
└── CHANGELOG.md
```

## Key concepts

### terraform-docs: generated input/output tables

[terraform-docs](https://terraform-docs.io/) reads `variables.tf`, `outputs.tf` and `versions.tf`
and writes Markdown tables. In **inject** mode it replaces only the part of the README between two
markers and leaves the hand-written text alone:

```markdown
## Usage
... hand-written ...

<!-- BEGIN_TF_DOCS -->
... generated: requirements, providers, resources, inputs, outputs ...
<!-- END_TF_DOCS -->
```

The settings live in `.terraform-docs.yml`, so every run (local, pre-commit, CI) gives the same
output. In CI, "regenerate and fail if `git diff` isn't empty" catches a forgotten update. That is
the meaning of *auto-generated documentation*: the tables can't drift from the code.

Consequence for the code: **the descriptions in `variables.tf` and `outputs.tf` become the
documentation.** Good descriptions matter more than before.

### pre-commit: checks before the commit exists

[pre-commit](https://pre-commit.com/) is a framework for Git hooks. `.pre-commit-config.yaml` lists
repositories with hooks and a pinned `rev`; `pre-commit install` registers them in `.git/hooks`.
From then on, `git commit` runs the hooks on the staged files and aborts if one fails or changes a
file.

- [`antonbabenko/pre-commit-terraform`](https://github.com/antonbabenko/pre-commit-terraform):
  `terraform_fmt`, `terraform_validate`, `terraform_docs`, `terraform_tflint`, `terraform_trivy`,
  `terraform_checkov`, … The hooks call the locally installed tools; they don't install them.
- [`pre-commit/pre-commit-hooks`](https://github.com/pre-commit/pre-commit-hooks): generic hooks
  like `trailing-whitespace`, `end-of-file-fixer`, `check-yaml`, `check-merge-conflict`.

Hooks are a convenience, not a guarantee: anyone can skip them with `git commit --no-verify` or
never run `pre-commit install`. That's why **CI runs the same checks again**.

### TFLint: what `validate` doesn't catch

`tofu validate` checks syntax and types. [TFLint](https://github.com/terraform-linters/tflint)
goes further: unused variables, missing descriptions, naming conventions, deprecated syntax and,
with the [AWS ruleset](https://github.com/terraform-linters/tflint-ruleset-aws), provider-specific
mistakes such as invalid instance types. Configuration lives in `.tflint.hcl`.

### Security scanning: Trivy and Checkov

We already used `trivy config` on Day 6. [Checkov](https://www.checkov.io/) is the scanner the page
uses. Both look for misconfigurations (no encryption, public access, no logging, …). Running two is
optional; what matters is that the scan **can fail the build**.

### Examples as tests

Every directory in `examples/` is a small root module that calls the module. They serve as
documentation ("how do I use this?") and as tests: CI runs `init` and `validate` in each of them,
so a breaking change to the interface fails there first.

### Versioning: CHANGELOG and tags

Consumers pin a module version, e.g. `source = "git::https://…?ref=v1.1.0"`. A `CHANGELOG.md`
([Keep a Changelog](https://keepachangelog.com/)) and [semantic versioning](https://semver.org/)
tell them what changed and whether an upgrade is safe: a new optional variable is a minor
version, a renamed variable is a major version.

## Where our setup differs from the page

| Topic | Page | Here | Why |
|---|---|---|---|
| Tooling | Terraform `>= 1.5`, aws `~> 5.0` | OpenTofu 1.13, aws `~> 6.0`, `required_version >= 1.8` | Day 6 module; `tofu test` with mocks needs a recent version |
| Tests | Terratest (`test/module_test.go`, Go, real AWS) | `tofu test` with a mocked provider (`tests/`), plus every example applied against LocalStack in CI | no AWS account needed, no cost, no cleanup risk |
| Workflow location | `.github/workflows/` inside the module | `.github/workflows/` at the **repo root**, with `paths: day-07/**` | GitHub only reads workflows from the repo root (same lesson as Day 3) |
| Security scan | Checkov with `soft_fail: true` | Checkov **and** Trivy, both failing the build; exceptions skipped in the code with a reason | `soft_fail: true` reports problems but never fails the job, so it can't enforce anything |
| Logging in the `complete` example | target bucket with ACL `log-delivery-write` | bucket policy for `logging.s3.amazonaws.com` | our buckets use `BucketOwnerEnforced`, which disables ACLs; AWS recommends the policy approach |

Two more things to watch for when copying from the page:

- The terraform-docs action reference shows up as `terraform-docs/[email protected]`. That's the
  site's email obfuscation mangling `gh-actions@v1.4.1`, not a real version.
- `terraform-docs` with `git-push: true` in CI commits to the branch from the workflow. That needs
  `contents: write` and surprises people. Failing on a diff and fixing it locally is simpler.
- The terraform-docs GitHub Action v1.4.1 (May 2025) still ships terraform-docs **0.20.0**. If your
  local version is newer, the generated tables can differ and the "docs up to date" check fails
  for nothing. CI here installs the same CLI version as locally instead.

## Tools

| Tool | Status | Install |
|---|---|---|
| OpenTofu | 1.13.11 | – |
| Trivy | 0.77.0 (upgraded from 0.67.2, see below) | `brew install trivy` |
| pre-commit | 4.7.0 | `brew install pre-commit` |
| terraform-docs | 0.25.1 | `brew install terraform-docs` |
| TFLint | 0.66.0 (AWS ruleset 0.50.0 via `tflint --init`) | `brew install --cask terraform-linters/tap/tflint` (no longer in Homebrew core) |
| Checkov | 3.4.14 | not needed: pre-commit installs it into its own environment; CI uses `pipx run` |

Hook versions: `antonbabenko/pre-commit-terraform` v1.109.6, `pre-commit/pre-commit-hooks` v6.0.0.
Actions: `opentofu/setup-opentofu` v2.0.2, `terraform-linters/setup-tflint` v6.3.2,
`aquasecurity/trivy-action` v0.36.0, all pinned to commit SHAs.

## How to verify

From the repository root:

```bash
docker compose -f day-07/docker-compose.yml up -d --wait     # LocalStack, only for applying examples

# All local checks in one go (fmt, validate, TFLint, docs, Trivy, tofu test, Checkov, YAML, ...)
pre-commit run --all-files --config day-07/terraform-aws-s3-bucket/.pre-commit-config.yaml

# Or one by one
cd day-07/terraform-aws-s3-bucket
tofu fmt -check -recursive
tofu init -backend=false && tofu validate
tofu test
tflint --init && tflint --recursive --config "$PWD/.tflint.hcl"
trivy config --severity HIGH,CRITICAL --exit-code 1 .
terraform-docs . && git diff --exit-code README.md

# What CI does with every example
cd examples/complete
tofu init -backend=false
tofu apply -auto-approve -var-file=localstack.tfvars
tofu plan -detailed-exitcode -var-file=localstack.tfvars    # exit code 0 = no drift
tofu destroy -auto-approve -var-file=localstack.tfvars
```

## My solution

### What changed compared to Day 6

```text
.github/workflows/
├── day-07-validate.yml        # CI: 5 jobs, examples applied against LocalStack
└── day-07-release.yml         # tag terraform-aws-s3-bucket/vX.Y.Z → GitHub release from CHANGELOG
day-07/terraform-aws-s3-bucket/
├── .pre-commit-config.yaml    # 12 hooks
├── .terraform-docs.yml        # inject mode, between BEGIN_TF_DOCS / END_TF_DOCS
├── .tflint.hcl                # Terraform ruleset (preset "all") + AWS ruleset 0.50.0
├── CHANGELOG.md               # 1.0.0 (Day 6), 1.1.0 (Day 7)
├── README.md                  # hand-written usage + generated inputs/outputs
├── main.tf variables.tf outputs.tf versions.tf
├── tests/s3_bucket.tftest.hcl # 14 → 24 tests
└── examples/
    ├── basic/  multi-environment/          # from Day 6
    └── with-lifecycle/  encrypted/  complete/   # new
```

**New module features** (needed for the new examples, so this is version 1.1.0):

| Input | What it does |
|---|---|
| `lifecycle_rules` | transitions and expiration for current and noncurrent versions, per prefix or whole bucket; validated (unique IDs, known storage classes, days ≥ 1) |
| `abort_incomplete_multipart_upload_days` | built-in rule on **every** bucket that aborts unfinished uploads (default 7 days) |
| `access_logging` | server access logs into a target bucket |
| `log_delivery_source_bucket_arns` | makes a bucket a log target through a bucket policy for `logging.s3.amazonaws.com`, which works with ACLs disabled |

The `complete` example builds its log bucket with the same module, so the log bucket is private,
versioned, encrypted and HTTPS-only too.

### Design decisions

- **Hooks and CI run the same tools at the same versions.** pre-commit is fast feedback, CI is
  the guarantee. A check that only exists in one of them is either skipped or a surprise.
- **The config sits next to the module, not in the repo root.** This repo has one folder per day;
  a root-level config would apply Terraform hooks to every day. A top-level `files:` filter limits
  the hooks to the module and its workflows, and `--config` points pre-commit at the file.
- **Fail on a docs diff instead of pushing from CI.** The page's `git-push: true` lets the workflow
  commit to your branch. Failing with a clear message keeps CI read-only (`contents: read`).
- **No `soft_fail`.** Every finding fails the build. The three deliberate exceptions are
  `#checkov:skip` comments in `main.tf`, each with a reason, so they're visible in code review.
- **Examples are applied, not just validated.** `validate` doesn't catch a provider rejecting a
  combination of settings. Each example gets its own LocalStack service container in a matrix job:
  `apply`, `plan -detailed-exitcode` (must be empty), `destroy`.
- **Third-party actions pinned to commit SHAs.** A tag can be moved; a SHA can't.

### Results

**pre-commit:** all 12 hooks pass in about 30 s once the hook environments are installed (the
first run takes about 80 s because pre-commit installs Checkov):

```text
trim trailing whitespace.................................................Passed
fix end of files.........................................................Passed
check yaml...............................................................Passed
check for merge conflicts................................................Passed
check for added large files..............................................Passed
Terraform fmt............................................................Passed
Terraform validate.......................................................Passed
Terraform validate with tflint...........................................Passed
Terraform docs...........................................................Passed
Terraform validate with trivy............................................Passed
OpenTofu tests (mocked AWS provider).....................................Passed
Checkov..................................................................Passed
```

**Do the hooks actually stop something?** I added a badly formatted, undocumented, unused
variable: `Terraform fmt` reformatted the file, `TFLint` reported
`variable "unused" is declared but not used`, and `Terraform docs` added the variable to the README.
Three hooks failed, so the commit would have been aborted.

**Tests:** 24 passed in 13.5 s (Day 6: 14). New: the built-in abort rule (also next to caller rules),
lifecycle rules, duplicate/reserved IDs, unknown storage classes, days below 1, access logging, the
log delivery policy statement and an invalid source ARN.

**Security scans:**

| Scanner | Result |
|---|---|
| Checkov 3.4.14 | 131 passed, 0 failed, 24 skipped (3 checks × 8 buckets in module and examples) |
| Trivy 0.77.0 | 0 HIGH/CRITICAL; 6 × LOW "bucket has logging disabled" for example buckets without access logging |

**Examples against LocalStack 4.14.0** (the same loop as in CI):

| Example | Resources | Second plan | Destroy |
|---|---|---|---|
| basic | 7 | no changes | ✅ |
| multi-environment | 21 | no changes | ✅ |
| with-lifecycle | 7 | no changes | ✅ |
| encrypted | 9 | no changes | ✅ |
| complete | 16 | no changes | ✅ |

**CI** ([run](https://github.com/floehden/advent-of-devops/actions/runs/47447085617)): all 9 jobs
green, 141 s in total, because the jobs run in parallel. The page's five jobs plus the examples
matrix, which applies instead of only validating:

```text
✓ Format, validate, test     (32s)    page: Terraform Validate (15s)
✓ TFLint                      (9s)    page: TFLint (12s)
✓ Security scan              (45s)    page: Security Scan (23s), Checkov + Trivy here
✓ Documentation up to date    (6s)    page: Documentation (8s)
✓ Example: basic            (116s)    page: Validate Examples (45s), validate only
✓ Example: multi-environment(127s)
✓ Example: with-lifecycle   (129s)
✓ Example: encrypted        (130s)
✓ Example: complete         (136s)
```

Where the time goes, using `complete` (136 s) as the example: `apply` against LocalStack 68 s,
starting the LocalStack container 26 s, `destroy` 14 s, second `plan` 10 s, `init` with the provider
download 8 s.

**Release:** pushing the tag `terraform-aws-s3-bucket/v1.1.0` created the
[GitHub release](https://github.com/floehden/advent-of-devops/releases/tag/terraform-aws-s3-bucket/v1.1.0)
with the 1.1.0 section of the CHANGELOG as release notes. The tag also started the Day 4 workflows,
which have a `paths:` filter but no `branches:` filter. GitHub ignores path filters for tag pushes,
so they now have `branches: [main]`, like the Day 3 workflow.

LocalStack stores the logging configuration and the log-delivery policy, but doesn't deliver
access logs. Whether logs really arrive can only be checked in real AWS.

### What the tools found

- **TFLint:** the module was clean. In the examples, `terraform_standard_module_structure` wanted
  the outputs in `outputs.tf` instead of `main.tf` (14 warnings, fixed).
- **terraform-docs:** `<name>` in a variable description vanished in the generated table because
  Markdown treats it as an HTML tag. Backticks fixed it. The descriptions are the documentation now.
- **Checkov `CKV_AWS_300` ("abort failed uploads"):** found a real gap. Incomplete multipart
  uploads were only cleaned up if the caller wrote lifecycle rules, and then only under their prefix.
  The module now adds a whole-bucket abort rule to every bucket. Upgrade note in the CHANGELOG: S3 has
  one lifecycle configuration per bucket, so rules managed outside the module get replaced.
- **…and a Checkov bug.** After the fix, `CKV_AWS_300` still failed whenever a caller added rules.
  A minimal reproduction showed why: a static `rule` block passes on its own but fails as soon as a
  `dynamic "rule"` block sits next to it. Checkov drops the static block. Skipped with that reason,
  and a test proves the built-in rule is still there.
- **Checkov `CKV_AWS_144` / `CKV2_AWS_62`:** cross-region replication and event notifications.
  Both need resources outside the bucket and depend on the use case, so they're skipped with a
  reason rather than forced on every bucket.
- **A pinned version can disappear.** The first CI run failed in the Trivy step before any scan:
  I had pinned v0.67.2 (my local version), and that GitHub release no longer exists. The tag is
  still there, but the release and its binaries return 404. Pinning protects against surprises in
  new versions, not against old ones being deleted. CI and my machine now both use v0.77.0, with the
  same findings.
- **The Day 6 `BucketNotEmpty` lesson, again.** I uploaded a test object to check encryption, deleted
  it, and `destroy` failed: the version and the delete marker were still there. The retry only had the
  bucket left to delete, because the protections had already been removed in the failed run.

### Comparison with the reference solution

| | Reference | Mine |
|---|---|---|
| Interface | renames to `bucket_name`, `kms_key_id`, adds `block_public_access` toggle | Day 6 interface kept (no breaking change → 1.1.0); public access block not switchable |
| Lifecycle | `lifecycle_rules` list, `null` default | list with `optional()` attributes, validation, built-in multipart abort rule |
| Logging | `log-delivery-write` ACL on the target bucket | bucket policy for `logging.s3.amazonaws.com` (ACLs are disabled) |
| Tests | Terratest in Go (file not shown on the page) | 24 mocked `tofu test` runs + every example applied against LocalStack |
| Security scan | Checkov, `soft_fail: true` | Checkov + Trivy, failing the build, documented skips |
| Docs in CI | terraform-docs action with `git-push: true` | same CLI version as locally, fail on diff, CI stays read-only |
| Pre-commit | fmt, validate, docs, tflint, checkov + generic hooks | the same plus Trivy and `tofu test`, OpenTofu via `--tf-path=tofu` |
| Release | `release.yml` (content not shown) | tag → GitHub release with the CHANGELOG section as notes; fails without an entry |

The reference is a good map of *which* tools belong in a module repo. Wiring them together shows
where they disagree with each other: Checkov and the module's own design, the docs action and the
local CLI, the page's ACL logging and its own `BucketOwnerEnforced`.

### Learnings

- **Generated docs change how you write code.** Variable descriptions are user documentation now,
  including Markdown pitfalls like `<name>`.
- **Run every check locally and in CI with the same version.** The terraform-docs action showed
  how easily they drift apart.
- **Security scanners find real issues and have real bugs.** `CKV_AWS_300` found a cost and hygiene
  gap and later produced a false positive. A minimal reproduction turns "the scanner is wrong" from an
  opinion into a fact, and a skip with a reason keeps it reviewable.
- **`soft_fail` is a report, not a gate.**
- **Examples are the cheapest integration tests** when an emulator can apply them, even if
  LocalStack can't prove everything (log delivery, HTTPS-only policy).
- **pre-commit in a monorepo** needs a `files:` filter and `--config`; the hooks themselves don't care.
- **In a monorepo, `paths:` filters are not enough.** Tag pushes ignore them, so a workflow without a
  `branches:` filter runs on every tag.
- **Versioning starts with the first consumer.** Adding a lifecycle configuration to every bucket is
  backwards-compatible in the interface but not in behavior, and the CHANGELOG is where to say so.

## Resources

- [terraform-docs](https://terraform-docs.io/) and its [GitHub Action](https://github.com/terraform-docs/gh-actions)
- [pre-commit](https://pre-commit.com/) and [pre-commit-terraform](https://github.com/antonbabenko/pre-commit-terraform)
- [TFLint](https://github.com/terraform-linters/tflint) and the [AWS ruleset](https://github.com/terraform-linters/tflint-ruleset-aws)
- [Checkov](https://www.checkov.io/) · [Trivy](https://trivy.dev/)
- [OpenTofu tests](https://opentofu.org/docs/cli/commands/test/)
- [S3 server access logging permissions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/enable-server-access-logging.html)
- [Keep a Changelog](https://keepachangelog.com/) · [Semantic Versioning](https://semver.org/)
