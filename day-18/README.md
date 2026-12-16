# Day 18 – Deploy a Static Site

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-18>
> **Difficulty:** Beginner · **Topic:** Cloud

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

A static site (HTML, CSS, JavaScript) in a **private S3 bucket**, delivered by **CloudFront** over
HTTPS, deployed by a script that a GitHub Actions workflow runs on every push.

```
visitor ──HTTPS──► CloudFront (cache, security headers, 403/404 → /404.html)
                      │ signed requests (origin access control)
                      ▼
                   S3 bucket, private (Day 7 module): only this distribution may read
                      ▲
deploy.sh ── build: assets/styles.<hash>.css, assets/app.<hash>.js, HTML pointing to them,
             metadata.json generated
          ── upload: assets (cached a year) → metadata, HTML (no-cache) → remove stale → invalidate
```

The bucket and the deploy run on **LocalStack**. CloudFront doesn't: LocalStack's free edition has
no CloudFront at all. Its configuration is checked with `tofu test` against a mocked provider.

## Today's Challenge

### Description

You have a static website (HTML, CSS, JavaScript) and need to host it reliably with global CDN
performance and HTTPS. Deploy it to AWS S3 with CloudFront for a production-ready static site
hosting solution.

### Task

Deploy a static website to AWS S3 with CloudFront CDN.

### Requirements

- Create S3 bucket for hosting
- Configure bucket for static website hosting
- Set up CloudFront distribution
- Configure custom domain (optional)
- Automate deployment with GitHub Actions

### Targets

- [x] Website accessible via HTTP/HTTPS: on LocalStack over HTTP; HTTPS is CloudFront's, configured
  and tested with mocks
- [x] CloudFront CDN serving content globally: configured, not deployed (no AWS account)
- [x] Automated deployment on push: to LocalStack on every push; to AWS once configured
- [ ] Custom domain configured (optional): not done, see [Design decisions](#design-decisions)
- [x] SSL certificate active: CloudFront's default certificate

### Sample app (from the page)

[site/](site/): `index.html` (a card with three features and a "Deployment Info" list),
`styles.css`, `app.js` (fetches `/metadata.json` and shows build id, deploy time and version) and
`metadata.json` with the placeholders `BUILD_ID_PLACEHOLDER` and `DEPLOY_TIME_PLACEHOLDER`. All four
are used **unchanged**; [site/404.html](site/404.html) is mine.

### Solution and validation (from the page)

[page/main.tf](page/main.tf): a bucket with a public access block, a bucket policy for CloudFront,
origin access control, and a distribution (`forwarded_values`, TTLs 0/3600/86400, 403 and 404 →
`/404.html`, default certificate). [page/deploy.yml](page/deploy.yml): on push to `main`, AWS keys
from secrets, `sed` the placeholders, `aws s3 sync . --delete`, invalidate `/*`.
[page/deploy.sh](page/deploy.sh): the same by hand, waiting for the invalidation. The checklist:
files in the bucket, distribution `Deployed`, `curl -I` gives 200 and an `x-cache` header,
invalidations listed, a missing page gives 404 with the custom error page.

## Key concepts

### Origin access control: a private bucket behind CloudFront

S3 has two ways to serve files. **Static website hosting** gives the bucket a public HTTP website
endpoint (index documents, redirects), but the bucket must be public and the endpoint has no HTTPS.
The **REST endpoint** behind CloudFront with **origin access control (OAC)** keeps the bucket
private: CloudFront signs each request (SigV4), and the bucket policy allows `s3:GetObject` only
for the service principal `cloudfront.amazonaws.com` with `AWS:SourceArn` = this distribution.
OAC only works with the REST endpoint, so the page's second requirement ("configure bucket for
static website hosting") and its own solution contradict each other; the solution is right.
CloudFront's `default_root_object` does the one thing website hosting is needed for here: `/`
serves `index.html`.

### 403 instead of 404

The policy grants `s3:GetObject`, not `s3:ListBucket`. Without the right to list, S3 doesn't tell a
caller whether an object exists: a missing object is **403 Access Denied**. The distribution must
therefore map 403 as well as 404 to the error page, and give the visitor a 404.

### Caching: no-cache HTML, immutable assets

Two kinds of files with opposite needs:

- **HTML and `metadata.json`**: the address never changes, the content does. `Cache-Control:
  no-cache`: browsers and CloudFront check for a new version every time (CloudFront keeps it for the
  cache policy's minimum TTL of 1 s).
- **CSS and JS**: the content hash is part of the name (`styles.d227798209.css`). New content is a
  new name, so the old name can be cached for a year: `public, max-age=31536000, immutable`.

So the HTML always points to the matching CSS and JS, and nobody gets new HTML with old CSS. The
invalidation after a deploy only needs the HTML paths.

### What LocalStack doesn't do

Probed with `localstack/localstack:4.14.0`: CloudFront isn't available (`not included in your
current license plan`). S3 works, but **doesn't enforce access**: an anonymous `GET` on a bucket with
all four public access blocks returned 200, `--acl public-read` was accepted although ACLs are
disabled, and a policy for `"Principal": "*"` was accepted although public policies are blocked.
So `verify.sh` checks the bucket's configuration, not whether a stranger can read it.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Target | real AWS | LocalStack 4.14.0 for the bucket and the deploy; CloudFront only in `tofu test` | no account, no costs; no CloudFront in LocalStack |
| Bucket | four resources in `main.tf` | the [Day 7 module](../day-07/terraform-aws-s3-bucket/), plus a new input for CloudFront | encryption, versioning, TLS-only policy, lifecycle already built and tested |
| Site files | at the top of the repository, next to `deploy.sh` and `terraform/` | in [site/](site/), unchanged, plus a 404 page | the deploy only takes what's in `site/` |
| Build | `sed` on `metadata.json` in place | [deploy.sh](deploy.sh) builds into `build/`: fingerprinted assets, generated metadata | sources stay untouched, cache headers per file type |
| Caching | `forwarded_values`, one TTL for everything | managed `CachingOptimized` policy, Cache-Control from the deploy | HTML always fresh, assets cached for a year |
| Headers | none | HSTS, CSP, `X-Frame-Options: DENY`, `nosniff`, referrer policy | the page calls the site "secure" |
| Workflow | AWS access keys in secrets, deploy on every push | LocalStack deploy and tests on every push; AWS deploy with OIDC, only after the tests and once configured | no long-lived keys; nothing deployed untested |

## Tools

| Tool | Version | For |
|---|---|---|
| LocalStack | 4.14.0 | S3 |
| OpenTofu | 1.13.11 | infrastructure, `tofu test` |
| AWS provider / random | 6.75.0 / 3.9.1 | resources / bucket name suffix |
| Day 7 module `terraform-aws-s3-bucket` | 1.1.0 + `cloudfront_distribution_arns` (unreleased) | the bucket |
| AWS CLI | 2.11 local, the runner's in CI | deploy, verify |
| jq, shasum, shellcheck, Trivy | 1.8, –, 0.12, 0.77 | metadata, fingerprints, scripts, IaC scan |

## How to verify

```bash
cd day-18
(cd terraform && tofu init && tofu test)  # 4 runs: CloudFront, LocalStack mode, two rejections

./setup.sh                    # LocalStack, bucket, deploy (~70 s, most of it the lifecycle rule)
./verify.sh                   # 20 checks (~20 s), including two redeploys

curl -s "$(tofu -chdir=terraform output -raw site_url)" | head -8
cat build/metadata.json

./mutate.sh page-deploy && ./verify.sh    # fails; ./setup.sh repairs
./setup.sh down
```

On LocalStack the site is plain S3: `index.html` opens path-style, but `app.js` fetches
`/metadata.json` from the host's root, which only works behind CloudFront.

---

## My solution

### Files

| File | What |
|---|---|
| [site/](site/) | the page's four files unchanged, and [404.html](site/404.html) (absolute paths: it's served for any URL) |
| [deploy.sh](deploy.sh) | build (fingerprints, metadata, reference check), upload in order, remove stale objects, invalidate |
| [terraform/main.tf](terraform/main.tf) | the bucket from the Day 7 module: versioned, old versions expire after 30 days |
| [terraform/cdn.tf](terraform/cdn.tf) | OAC, security headers policy, the distribution |
| [terraform/tests/unit.tftest.hcl](terraform/tests/unit.tftest.hcl) | the distribution and the bucket policy, with a mocked provider |
| [terraform/localstack.tfvars](terraform/localstack.tfvars) | LocalStack, without the CDN |
| [setup.sh](setup.sh), [verify.sh](verify.sh), [mutate.sh](mutate.sh) | deploy, check, break on purpose |
| [docker-compose.yml](docker-compose.yml) | LocalStack 4.14.0, S3 only, on `127.0.0.1` |
| [page/](page/) | the page's solution files, unchanged |
| [../.github/workflows/day-18-static-site.yml](../.github/workflows/day-18-static-site.yml) | checks, LocalStack deploy with mutations, AWS deploy |
| [Day 7 module](../day-07/terraform-aws-s3-bucket/) | new input `cloudfront_distribution_arns` and output `bucket_policy`, with tests ([CHANGELOG](../day-07/terraform-aws-s3-bucket/CHANGELOG.md)) |

### Design decisions

- **Reuse the Day 7 module.** Its first real consumer needed one thing it didn't have: a bucket has
  only one policy, so CloudFront's read statement has to come from the module, like the log
  delivery statement already did. The new input adds it next to `DenyInsecureTransport`; three new
  module tests, docs regenerated, listed under *Unreleased* in its CHANGELOG. Day 18 uses it by
  path; a release would be `terraform-aws-s3-bucket/v1.2.0`.
- **Build, then upload.** `deploy.sh` never edits `site/`. The page's version replaces the
  placeholders in the working copy, so the second manual deploy finds none and shows the old build
  id, and the edited file is one `git commit -a` away from the repository.
- **Upload order.** Assets first (new names, nothing points to them yet), then `metadata.json`,
  then the HTML, then delete what the new build doesn't have. At no point does a page point to a
  file that isn't there. The page's `aws s3 sync --delete` uploads and deletes in whatever order
  it lists the files.
- **Only what's built goes up.** The page's two deploy paths each exclude a different list, and each
  misses what the other excludes (see below).
- **Errors.** 403 and 404 from S3 become `/404.html` with status 404, cached for 60 s.
- **Security headers** through a response headers policy, on every response including error pages.
  The CSP is `default-src 'self'` and more: the site has no inline code and loads nothing from
  elsewhere, and `verify.sh` checks that it stays that way.
- **TLS.** With the default `*.cloudfront.net` certificate, CloudFront always accepts TLS 1.0.
  TLS 1.2 as the minimum needs a custom domain with an ACM certificate (in us-east-1) and a DNS
  record, so: domain, certificate, `aliases`, `minimum_protocol_version = "TLSv1.2_2021"`. Not done
  here: there's no domain to use. Trivy's finding for it is ignored with that reason in
  [cdn.tf](terraform/cdn.tf), as are WAF (billed; a site without forms gets Shield Standard) and
  access logs.
- **`PriceClass_100`**: edge locations in North America and Europe only, the cheapest class.
- **Versioning with a 30-day expiry** of old versions: a deploy can be rolled back by restoring the
  previous versions, and they don't pile up.
- **The AWS deploy uses OIDC**: GitHub issues a short-lived token, AWS trades it for the role's
  credentials. No access keys stored in GitHub. It runs after the LocalStack job, so a change that
  fails the tests isn't deployed.

### Results

On LocalStack 4.14.0, MacBook (arm64):

- **Deploy from scratch:** 72 s for `./setup.sh`: 8 resources (the bucket and its configuration),
  of which 55 s is the provider waiting for the lifecycle rule. The site deploy itself takes 3 s.
- **Build:** 5 files, 5.2 KB: `index.html`, `404.html`, `metadata.json`,
  `assets/styles.d227798209.css`, `assets/app.2deac05cbe.js`.
- **[verify.sh](verify.sh):** 20 of 20 in 22 s: 8 on the bucket, 8 on the content, 3 on
  redeploys, 1 on drift.
- **`tofu test`:** 4 of 4. Changing the error mapping back to the page's (403 → 403) fails the
  `cdn` run.
- **Day 7 module:** 27 of 27 `tofu test` runs with the three new ones; TFLint and Trivy clean.
- **Trivy** on [terraform/](terraform/): no HIGH or CRITICAL findings after the three documented
  ignores; one LOW (no access logging on the bucket).

### What the tests found

| Mutation | Result |
|---|---|
| none | 20 passed |
| the page's deploy (its workflow's commands, its repository layout) | 11 failures (the header check reports each file): `deploy.sh` is in the bucket; no 404 page; no Cache-Control on any file; relative references; metadata without commit and environment |
| a bucket policy that lets anyone read | 3 failed: the public statement, the missing TLS-only statement, and drift |

Both run in CI as well.

**CI** ([run 49854900182](https://github.com/floehden/advent-of-devops/actions/runs/49854900182)):
passed on the first run, in 5 minutes. `tofu test` 4 of 4, Trivy clean; on LocalStack 8 resources,
`verify.sh` 20 of 20, the mutations failed with the same counts as locally (11 and 3), and 20 of 20
again afterwards. The AWS job was skipped, as intended without its variables. The module change
also passed the Day 7 workflow ([run 49854900611](https://github.com/floehden/advent-of-devops/actions/runs/49854900611)),
including Checkov and all five examples applied to LocalStack.

**The page's two deploy paths publish each other.** Its workflow excludes `.git/*`, `.github/*`,
`README.md` and `terraform/*`, so it uploads `deploy.sh` (shown in the mutation). Its `deploy.sh`
excludes `.git/*`, `*.sh`, `terraform/*` and `*.md`, and `.git/*` doesn't match `.github/`: a dry
run uploads `.github/workflows/deploy.yml`. Both end up readable by anyone through CloudFront. An
allow list (build into a directory, upload only that) can't miss a file this way.

**LocalStack enforced none of S3's access settings** (see [above](#what-localstack-doesnt-do)), as
it didn't enforce IAM on [Day 17](../day-17/README.md#what-the-tests-found). A policy test against
the emulator can only check the configuration.

### Comparison with the reference solution

| | Page | Mine |
|---|---|---|
| Missing page | 403 and 404 → `/404.html`, but the site has no `404.html`; a missing page comes from S3 as **403**, and the 403 mapping keeps 403. Checklist step 6 expects 404 | `404.html` exists; both → 404 |
| Bucket | private, OAC | the same, plus TLS-only policy, versioning, encryption, lifecycle (Day 7 module) |
| Cache | `forwarded_values` (legacy), 1 h default for everything, no Cache-Control | managed cache policy, `no-cache` HTML, immutable fingerprinted assets |
| Versioned asset URLs | a best practice on the page, not used | content hash in the name |
| Deploy | `sync --delete` in any order; edits `metadata.json` in place | build directory, ordered upload, sources untouched |
| What gets published | the workflow uploads `deploy.sh`; `deploy.sh` uploads the workflow | exactly the build |
| Invalidation | `/*` after every deploy | only the non-fingerprinted paths (`/`, the HTML, metadata) |
| Security headers | none | HSTS, CSP, no framing, nosniff, referrer policy |
| CI credentials | `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` in secrets | OIDC role, no stored keys |
| Before deploying | nothing | `tofu test`, Trivy, LocalStack deploy, `verify.sh`, two mutations |
| TLS minimum | TLS 1.0 (default certificate) | the same, documented; needs a custom domain |
| Bucket name | required input, must be globally unique | `<name>-<environment>-<random>` |

What the page has that I don't: it was meant to run on AWS, and its checklist (distribution
`Deployed`, `x-cache`, a real 404 over HTTPS) tests the CDN itself. Here, CloudFront is only tested
as configuration. A first real deploy would still have to run those six commands.

### Learnings

- **An emulator decides what you can test.** Without CloudFront in LocalStack, half of today is
  `tofu test`, which checks what I asked for, not what AWS does with it. Saying so is part of the
  result.
- **Upload an allow list, not "everything except".** Two exclude lists for the same repository, and
  each missed what the other caught.
- **Fingerprinted names solve caching and deploy order together.** Immutable assets can be cached for
  a year, the HTML can't point to a file that doesn't exist yet, and the invalidation shrinks to the
  HTML.
- **Without `s3:ListBucket`, "not found" is 403.** The error mapping has to know that.
- **A module earns its keep when it's used.** Day 7's module had to grow one input for its first
  real use, and the tests from Day 7 made that change safe.
- **Build steps shouldn't edit sources.** A deploy that rewrites tracked files works once.

---

## Resources

- [CloudFront: restricting access to an S3 origin (OAC)](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-restricting-access-to-s3.html)
- [CloudFront: managed cache policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html)
- [CloudFront: custom error responses](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/GeneratingCustomErrorResponses.html)
- [CloudFront: response headers policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/adding-response-headers.html)
- [CloudFront: supported protocols and ciphers](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/secure-connections-supported-viewer-protocols-ciphers.html)
- [S3: 403 for missing objects without ListBucket](https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html)
- [GitHub Actions: OIDC with AWS](https://docs.github.com/en/actions/security-for-github-actions/security-hardening-your-deployments/configuring-openid-connect-in-amazon-web-services)
- [MDN: Cache-Control `immutable`](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cache-Control#immutable)
