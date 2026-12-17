# Advent of DevOps 2026: Security, Scaling and the Cloud, Days 13–20

*December 20, 2026 · Days 13–20 of 25 · [Code and notes for every day](https://github.com/floehden/advent-of-devops) · [Part 1: Days 1–7](https://medium.com/@florian.loehden/f8f5f9d06e4f) · [Part 2: Days 8–12](https://medium.com/@florian.loehden/9365cb2ab704) · [Also on Medium](https://medium.com/@florian.loehden/aac350cd70f1)*

Twenty days into [Advent of DevOps](https://devops-daily.com/advent-of-devops) by DevOps Daily,
four fifths of the calendar are behind me. The first twelve days built a foundation:

- containers and CI/CD (Days 1–5),
- Infrastructure as Code with a tested S3 module (Days 6–7),
- Kubernetes, Helm and observability (Days 8–12).

[Part 1](https://medium.com/@florian.loehden/f8f5f9d06e4f) and
[part 2](https://medium.com/@florian.loehden/9365cb2ab704) cover those. The eight days since then were
the most varied stretch so far:

- a security scan,
- network debugging,
- a deployment script in Bash,
- autoscaling,
- serverless functions,
- a static site on a CDN,
- load testing,
- secrets management.

Eight topics, eight sets of tools. And yet the same few lessons kept coming back, which is why I
think the calendar format works so well.

## Why it keeps working

**The days build on each other, even across topics.** The S3 module from Day 7 hosted the static
site on Day 18 and got its first new input there. Metrics from Day 11 drove the autoscaler on
Day 16. A fix from Day 17 (arm64 functions need an arm64 runner) would have saved Day 20 a failed
CI run, if I had remembered it. When the tools change every day, the connections between them are
what you actually learn.

**Small portions leave room for the "why".** Each challenge is one focused problem. The happy path
rarely takes long; the questions after it do:

- Why does an autoscaler that scaled up fine never scale down?
- Why does an API answer `200` after its function lost its permissions?
- Why does a health endpoint take 19 seconds to answer?

**The reference solution is a second opinion, if you run it.** Every page reveals a reference
solution at the end. In part 2, I started running them instead of only reading them. In this
stretch, that was the most revealing step of almost every day, as you'll see below.

**Even if you solve it with the assistance of AI you can still learn a lot and get fascinating ideas
and insights.** I work through the calendar with an AI assistant. It writes a lot of the YAML and
Bash. It doesn't decide which number to distrust, which check to break on purpose, or when a green
result is too good to be true. That's where the learning is.

## Days 13–20 at a glance

| Day | Challenge | Topic | Headline result |
|---|---|---|---|
| 13 | [Security Scan](https://github.com/floehden/advent-of-devops/tree/main/day-13) | Security | the vulnerable image: **24 CRITICAL, 592 HIGH** (the page expects 3 and 12); the fixed one: 0 in Trivy |
| 14 | [Networking Debugging](https://github.com/floehden/advent-of-devops/tree/main/day-14) | Kubernetes | 3 faults, one hidden behind another; the reference fix blocks DNS |
| 15 | [Bash Scripting Day](https://github.com/floehden/advent-of-devops/tree/main/day-15) | Automation | rollback on failure and on SIGTERM within 1 s; 81 tests on bash 3.2 and 5.3 |
| 16 | [Autoscaling](https://github.com/floehden/advent-of-devops/tree/main/day-16) | Kubernetes | **0 of 359,312** requests failed while scaling up and down; a custom-metric HPA |
| 17 | [Serverless Deploy](https://github.com/floehden/advent-of-devops/tree/main/day-17) | AWS Lambda | 48 resources, 36 checks; the emulator doesn't enforce IAM |
| 18 | [Deploy a Static Site](https://github.com/floehden/advent-of-devops/tree/main/day-18) | S3 & CloudFront | private bucket, CDN with origin access control, fingerprinted assets |
| 19 | [Load Testing](https://github.com/floehden/advent-of-devops/tree/main/day-19) | Performance | `/health` at **19 s** under overload; capacity doubled on the same 2 CPUs |
| 20 | [Secrets Management](https://github.com/floehden/advent-of-devops/tree/main/day-20) | Security | two password rotations under load, **0 of 292** requests failed |

Every day has a verification script that runs locally and in GitHub Actions. Most of them also
have mutation tests: break the solution on purpose and check that the verification notices.

## Day by day

### Day 13: Security scan

Scan an image, its dependencies, a Dockerfile, Terraform, Kubernetes manifests and the code for
secrets, then fix what the scanners find. I used Trivy, Grype, Checkov, hadolint, gitleaks and
npm audit, behind one script with a clear exit code.

The page expects "3 CRITICAL, 12 HIGH" in its vulnerable image. Trivy found **24 CRITICAL and 592
HIGH**: the base image is Debian 10, long past its end of life. The fixed image (Alpine, pinned by
digest, non-root, npm removed) has **0** findings in Trivy. Most findings came from things the app
doesn't need, so removing beat patching.

The real lesson was how easily a scanner says "clean":

- Trivy and Checkov skip a path that doesn't exist, with exit code 0.
- Invalid YAML is skipped silently.
- A bucket without its KMS key passes both scanners, because the module's condition is "unknown"
  when they evaluate it. Only `tofu test` notices.
- The page's own check, `checkov --check CRITICAL,HIGH`, reports `passed: 0, failed: 0` on the
  vulnerable code: severity filtering needs an API key. That check can't fail.

The page's reference script reports **`PASSED`** on its own fixed files, although its `secure.tf`
doesn't even validate, has a Trivy CRITICAL, and fails 14 Checkov checks. The CI run took three
attempts: Docker reports an image's user as an empty line on macOS and as `null` on GitHub's
runners.

### Day 14: Networking debugging

Pods are `Running` and `Ready`, and nothing can talk to anything. There were three faults:

1. a default-deny NetworkPolicy that also blocks DNS,
2. a Service selecting `app: api` while the pods are labeled `app: backend`,
3. a missing Service for the frontend.

The second fault was hidden by the first: with DNS blocked, you never get far enough to see the
wrong selector. Debugging along the path helped: resolver, DNS, Service IP, endpoints, pod port,
policy. So did one rule of thumb: a **timeout** means something drops the packet (a policy), while
a **fast refusal** (here about 115 ms) means nothing listens.

The reference solution doesn't work. Its DNS policy selects the namespace by a label `name:
kube-system` that doesn't exist, so DNS stays blocked. It only appears to work on a network plugin
that doesn't enforce policies at all. That turns the page's own advice, "don't block DNS", around.

My own mistakes were instructive too. A duplicate key in `matchLabels` made a policy protect the
wrong pods, and `kubectl apply` accepted it without a word, even with a server-side dry run. Only
`kubeconform -strict` rejects it. And `kubectl port-forward` ignores NetworkPolicies entirely, so
it's useless for testing them.

### Day 15: Bash scripting day

A deployment script for a small Go app on a kind cluster: validate, check prerequisites, take a
lock, build and push (or reuse an image by digest), apply, wait for the rollout, verify, and roll
back if anything fails. That includes a `Ctrl-C` or `SIGTERM` in the middle: the script rolls back
and exits 143 within a second. 81 tests run on macOS's bash 3.2 and on bash 5.3 in CI.

The happy path is six commands. The other 500-odd lines handle failure, and the page's reference
script shows why that matters:

- its `rollback()` function is defined, and **nothing calls it**;
- a broken version exits 1 after 68 seconds, with no rollback;
- a first deployment fails after it has already pushed the image and created the namespace;
- a failed health check still counts as "verified".

Its backup script backs up every Secret in the cluster, bootstrap token included. It deletes every
`*.yaml` in the backup directory, so a notes file of mine was gone. A restore brings back the
broken version.

Two more lessons:

- **bash 3.2, still the bash on every Mac,** runs the ERR trap inside `$(...)` even when the caller
  checks the result. Six lines reproduce it, and bash 5.3 doesn't do it.
- **A mutation test found a loose limit.** With the deploy running in the foreground, a `SIGTERM`
  took 58 seconds to handle, and my test allowed 60. Nothing failed. The limit is now 15 seconds.

### Day 16: Autoscaling

A Horizontal Pod Autoscaler on CPU, the same as the page's. Then a second app that scales on
requests per second, through Prometheus and prometheus-adapter. k6 generates load at a fixed rate
from inside the cluster. Both apps scale up within about 40 seconds and come back to 2 replicas
after about 5½ minutes. Requests failed: **0 of 359,312** and **0 of 6,001**.

That zero needed a readiness probe. Scaling up is a deployment of new pods: without the probe,
**24 of 180,001** requests hit pods that weren't listening yet.

The page's configuration taught the most expensive lesson of the stretch:

- **Three HPAs on one Deployment** all report `AmbiguousSelector`, and the CPU autoscaler that had
  been working stops doing anything.
- **A missing metric stops scale-down, not scale-up.** The page's multi-metric HPA asks for a
  metric that doesn't exist. It scaled from 2 to 4 replicas on CPU, and was **still at 4 ten
  minutes after the load ended**. It scales up, never down: it only costs money.
- **The custom metric never arrives.** The page has no Prometheus, no adapter and no rule, and the
  app isn't deployed.

The page's busybox load generator taught me to check the load generator first. It used 154m CPU
to produce a load that cost nginx 6–7m.

### Day 17: Serverless deploy

Four Lambda functions behind API Gateway, a DynamoDB table and log groups with retention, deployed
with OpenTofu to LocalStack: 48 resources in a minute, 36 checks, one IAM role per function.

The most important finding was about the emulator, not the code. I deleted one function's
permission to read the table, as a mutation test. **The API still answered 200.** LocalStack's
free edition doesn't enforce IAM. So the verification checks the policy documents themselves, and
the README says clearly which claims the emulator can't test.

My scariest mistake of the calendar so far happened here. AWS CLI 2.11 ignores the
`AWS_ENDPOINT_URL` variable, so one `aws logs` command went to real AWS instead of LocalStack.
Only the dummy credentials made it harmless. Dummy credentials are a safety net I'll keep using.

The page's own checklist fails on its own code. Its first `invoke` command is rejected ("Invalid
base64"). With that fixed, the hello function crashes with a `TypeError`. One of its routes points
to a handler that doesn't exist.

### Day 18: Deploy a static site

A private S3 bucket (the Day 7 module, which got a new input for it), CloudFront with origin access
control and security headers, a deploy script with fingerprinted asset names, and GitHub Actions
with OIDC instead of stored keys. Fingerprinting solves two problems at once: cache invalidation
and deploy order.

LocalStack's free edition has no CloudFront, so the CDN is only tested as configuration, with
mocked providers. And it doesn't enforce S3 access either:

- an anonymous `GET` on a fully blocked bucket returned 200;
- a public-read ACL was accepted on a bucket with ACLs disabled.

An emulator decides what you can test. Saying so is part of the result.

The page's two deploy paths publish each other: its workflow uploads `deploy.sh`, and the script's
exclude pattern `.git/*` doesn't match `.github/`, so it uploads the workflow. My verification
counts **11 failures** when it runs the page's deploy. An allow list of what to upload is safer
than "everything except".

### Day 19: Load testing

The page's Express app has a CPU-heavy endpoint. I tested it with k6 at fixed request rates, the
open model, which keeps sending requests when the app slows down instead of politely waiting. Two
containers with the same 2 CPUs ran the page's app and an improved one that moves the CPU work to
worker threads.

Overloading `/cpu` made **`/health` take 19 seconds** on the page's app: one busy event loop blocks
every endpoint, including the one your orchestrator uses to decide whether the app is alive. With
the fix, `/health` stays under a millisecond, and capacity doubled from 800 to 1,600 requests per
second. A load test at expected traffic finds none of this: at 50 requests per second, the CPU
endpoint keeps one thread busy 5 % of the time.

Running the page's material:

- **Its own load test fails on its own app**: p95 856 ms against a 500 ms threshold, by design,
  since at least half of its requests take longer than 500 ms.
- **Its sample output can't be real**: 25,000 requests at 417 per second with p95 95 ms. Measured:
  10,878 requests at 36 per second, p95 856 ms.
- **Its wrk script reports "Errors: 0"** against a server that answered 500 to all 349,807
  requests: the counters live in each wrk thread, and the report sees none of them.

My first CI run failed with `permission denied`: k6 runs as user 12345, and on Linux the mounted
results directory belongs to the runner's user. Docker Desktop on macOS doesn't enforce that, the
same blind spot as on Day 11.

### Day 20: Secrets management

Hardcoded passwords out, AWS Secrets Manager in, with:

- a customer-managed KMS key,
- secret values that never enter the OpenTofu state (ephemeral values, write-only arguments),
- External Secrets Operator syncing them into a kind cluster with encryption at rest and an audit
  log,
- a rotation function that alternates between two database users, so a valid login always exists
  while a password changes.

Rotation is the real test of a secrets setup. Through two rotations under load, the app, which
reads its credentials from files on every request, failed **0 of 292** requests. A copy that reads
environment variables, the page's way, kept working after the first rotation and failed after the
second. In a manual run, that was **240** failed requests. Open connections survive a password
change, so in production that failure would show up days later, at the next restart.

The page's rotation function drops the host and database name from the secret, so the page's own
External Secret then fails to sync. Its `.gitignore` ignores files of its own solution. And its
audit check, `LastAccessedDate`, is a date rounded to the day: no who, no what.

Two of my own mistakes stand out:

- **A login check that couldn't fail.** "The old password no longer works" connected to the
  database over localhost, which the image trusts whatever the password.
- **A lesson I didn't carry over.** The first CI run didn't rotate at all: the rotation function
  is arm64, and an x86 runner can't start it. Day 17 had taught me exactly that.

## What came up more than once

### 1. A check you've never seen fail proves nothing

This was the theme again, in a new form every day:

- scanners that report clean on input they never read (Day 13),
- a severity filter that can never fail (Day 13),
- a time limit loose enough to pass a 58-second signal handler (Day 15),
- a resource check that passed without the CPU request, because Kubernetes copies the limit into
  it (Day 16),
- a report that prints "Errors: 0" against 349,807 errors (Day 19),
- a login test against a database that trusts localhost (Day 20).

Mutation tests caught most of them. Breaking things on purpose is now part of every day's routine,
and it pays off nearly every time.

### 2. The unhappy path is the actual job

The happy path of a deployment script is six commands; the rest handles failure (Day 15). An
autoscaler has to come back down (Day 16). A secrets setup has to survive rotation (Day 20). An app
has to stay healthy when one endpoint is overloaded (Day 19). The page's references mostly test
that things start. The interesting bugs were all in what happens after.

### 3. Know what your emulator can't check

LocalStack and mocked providers made Days 17, 18 and 20 possible without an AWS account, at no cost
and with no risk. But the free edition doesn't enforce IAM or S3 access, and has no CloudFront and
no CloudTrail. One rotation option even crashes it. An emulator that accepts everything makes
every permission test pass. Writing down which claims weren't tested is part of an honest result.

### 4. Your environment is still part of the bug

- Docker reports an image's user differently on macOS and Linux (Day 13).
- bash 3.2 and 5.3 disagree about traps (Day 15).
- Docker Desktop hides file ownership (Day 19, again after Day 11).
- arm64 functions don't start on x86 runners (Days 17 and 20).

Running every day in CI, on Linux, is what found them. Remembering the fixes is a separate skill;
Day 20 showed I still need to work on that one.

### 5. Running the reference beats reading it

On paper, the reference solutions looked fine. Run, they:

- report `PASSED` on invalid code (Day 13),
- block the DNS they're meant to allow (Day 14),
- never call their rollback (Day 15),
- scale up and never down (Day 16),
- crash on their own checklist (Day 17),
- publish their own deploy files (Day 18),
- fail their own load test (Day 19),
- break their own secret sync (Day 20).

They also got the structure right almost every time: the right tools, the right order, the right
list of don'ts. Running them is how you find out which part is which.

## What's next

Five days to go:

- a reusable template repository (Day 21),
- a local Kubernetes cluster (Day 22),
- a container networking puzzle (Day 23),
- hardening a configuration (Day 24),
- and, on Day 25, writing up the whole journey.

If you want to follow along, everything is in
[the repository](https://github.com/floehden/advent-of-devops). Each day's folder has the challenge,
the concepts, my solution, the measurements, what the tests found, and the comparison with the
reference. And if you're doing Advent of DevOps yourself, I'd love to hear what surprised you.

---

*This post was written with AI assistance.*
