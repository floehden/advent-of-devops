# Advent of DevOps 2026: 25 Days, Looking Back

*December 25, 2026 · Days 21–25 and the whole calendar · [Code and notes for every day](https://github.com/floehden/advent-of-devops) · [Part 1: Days 1–7](https://medium.com/@florian.loehden/f8f5f9d06e4f) · [Part 2: Days 8–12](https://medium.com/@florian.loehden/9365cb2ab704) · [Part 3: Days 13–20](https://medium.com/@florian.loehden/aac350cd70f1) · [Also on Medium](https://medium.com/@florian.loehden/38745c1d534d)*

The last door of [Advent of DevOps](https://devops-daily.com/advent-of-devops) by DevOps Daily
doesn't ask for another cluster. Day 25 asks you to look back: write down what you learned, tidy
up the repository, and share it. This post is my answer, and the last part of the series.

Twenty-four days took me from a 5 MB Docker image to a hardened Kubernetes deployment, with
CI/CD, Terraform, Helm, observability, security scans, autoscaling, serverless, load testing and
secrets management in between. Below: the last four challenges, what the whole calendar looks like
in numbers, and the lessons that held from the first day to the last.

## Why I started

The field is huge. It's easy to get lost in a 200-page tutorial or a course you never finish. An
advent calendar has the opposite property: the portions are small, one challenge a day, and the
next door opens tomorrow whether you're "done" or not. I hoped that would get me through topics I
had only read about, and fill the gaps between the parts I already knew.

It did, though not quite the way I expected. The challenges themselves rarely took long. The
questions after them did, and those were where the learning was.

## How I worked

Every day got the same treatment:

- **A folder with a README**: the challenge, the concepts behind it, my solution, the measured
  results, what the tests found, my mistakes, and a comparison with the reference solution.
- **A verification script** that checks what a user would experience, not just that something
  started.
- **CI on Linux.** My Mac and GitHub's runners disagreed more often than I'd have guessed.
- **Mutation tests**, from the second week on: break the solution on purpose and check that the
  verification notices.
- **Running the page's reference solution**, not just reading it.

I worked through the calendar with an AI assistant. It wrote most of the YAML and Bash, and it
made plenty of the mistakes listed in the READMEs. **Even if you solve it with the assistance of
AI you can still learn a lot and get fascinating ideas and insights.** The assistant doesn't
decide which number to distrust, which check to break on purpose, or when a green result is too
good to be true. That's where the learning was, for both of us.

## The last stretch: Days 21–24

- **Day 21, [Create a Reusable Template Repo](https://github.com/floehden/advent-of-devops/tree/main/day-21)** (automation):
  published as a real template; the first real release found a bug every local check had missed.
- **Day 22, [Run a Local Cluster](https://github.com/floehden/advent-of-devops/tree/main/day-22)** (Kubernetes):
  the same dev loop on kind and k3d, 73 checks on both; a one-second file sync took the app offline
  for 10 seconds.
- **Day 23, [Container Networking Puzzle](https://github.com/floehden/advent-of-devops/tree/main/day-23)** (Docker):
  my Mac's Docker didn't isolate networks from each other; a stock Docker Engine did.
- **Day 24, [Harden a Config](https://github.com/floehden/advent-of-devops/tree/main/day-24)** (security):
  67 runtime checks and a TLS grade of A+; Kubernetes' strictest Pod Security level admitted root
  pods.

### Day 21: A reusable template repository

A GitHub template for Node.js services: 16 pre-commit hooks (gitleaks, ESLint, Prettier,
ShellCheck, actionlint, zizmor and more), tests with a coverage gate, a non-root image, every
action pinned to a commit SHA, Dependabot, and a release workflow that needs no secrets. An
`init.sh` turns a fresh copy into your project, and CI fails until you run it.

This time I didn't stop at local tests. I published the template, created a demo project from it,
and ran two real releases. The first release had wrong release notes: my CHANGELOG parsing read to
the end of the file. No local check had covered it.

Three more findings:

- **A gitleaks hook only scans staged changes.** In CI there are none, so it never saw a token
  committed with `--no-verify`. CI now scans the whole history too.
- **Node's coverage ignores files no test loads.** A new module without any test left coverage at
  100 %.
- **Templates copy files, not settings.** A project made from the template has no secrets and no
  branch protection, and fixing the template doesn't fix the projects already made from it.

The page's own template fails at its first CI step: no lock file, no tests, no ESLint
configuration, and a Docker build that breaks. Its two hook managers, husky and pre-commit, block
each other.

### Day 22: A local Kubernetes cluster

The page leaves the tool open, so I built the setup twice, on kind and on k3d. Both get the same
app, Gateway, local registry and dev loop with Skaffold and Tilt; 73 checks pass on both. kind is
plain upstream Kubernetes. k3s, which k3d runs, comes smaller (a 252 MiB node image against
885 MiB) and with extras: a load balancer, metrics and, in 1.37, the Gateway API CRDs.
Installing those a second time sometimes failed on k3d.

The finding of the day only showed up under traffic. Skaffold and Tilt restart every replica at
the same moment when they sync a file, and with NGINX Gateway Fabric's defaults both pods are then
out of rotation for 10 seconds. In 4 of 4 runs, about 70 % of requests failed. One policy setting
brought that down to 4–5 failed requests. Without traffic, I would never have seen it.

Also: "localhost" means a different machine for your shell, Docker's VM, a node and a pod, which is
why the page's registry setup can't work. And on a Mac, port 5000 is AirPlay.

### Day 23: A container networking puzzle

Five services on three Docker networks, no fixed IPs, no `container_name`, a database that only
its API can reach. nginx looks up the backend at request time, so it starts before the backend
exists and finds new replicas without a reload.

To test isolation, the verification starts probe containers on each network and tries to connect
by name, by IP and to the internet. On my Mac (OrbStack), **lookups by name failed, but
connections by IP to another network's database worked**. On a stock Docker Engine, the same
compose file blocks both. Isolation turned out to be a property of the engine, not only of the
compose file.

Two more:

- **A port on a container that's only on internal networks is silently ignored.** No warning,
  nothing listens. I only noticed because a mutation test passed when it should have failed.
- **The first CI run failed on DNS.** nginx waited its default 30 seconds for an outside DNS server
  that never answered. Locally, it always answered. One line fixed it: `resolver_timeout 2s`.

The page's solution doesn't start without a password variable, and its API can't log in even with
one. Its test script restarts the crashed nginx without noticing, and exits 0 when it prints ❌.

### Day 24: Harden a config

An app with default passwords, root containers, missing headers and weak TLS, hardened until every
scanner passes: images without a shell, Pod Security `restricted`, user namespaces, default-deny
network policies, TLS 1.2+ only (testssl.sh grade A+), eight security headers on every response,
and no default credentials at all. 67 runtime checks, six scanners that can each fail the build,
seven mutations.

The surprises:

- **Pod Security `restricted` admits root pods** when they run in their own user namespace. I only
  found out because my "root is rejected" mutation passed. An admission policy now rejects them, and
  it has to cover `kubectl debug` too: my first version let a root debug container into a production
  pod.
- **My TLS test tested the library, not my config.** The image's OpenSSL refuses TLS 1.0 on its own,
  so enabling it in nginx changed nothing.
- **No Alpine-based nginx image** I tried was free of fixable HIGH/CRITICAL vulnerabilities (3 to
  77 of them).
- **CI failed four times** before I found out why user namespaces worked on my Mac and not on
  GitHub's runner: kind mounts two files over the host's DMI data, which the runner's VM has and my
  Mac's doesn't, and the kernel then refuses a fresh sysfs inside a user namespace.

The page's "hardened" image can't start: `chmod -R 550 /app` locks out the app's own user. Its
pods ask for AppArmor, which kind doesn't have, and the ReplicaSet created 408 replacement pods in
about a minute.

## The calendar in numbers

- **25 days**, 24 of them with code, one folder each.
- **22 GitHub Actions workflows** and **100 CI runs**. 22 of them failed; many of those were
  differences between my Mac and GitHub's Linux runners that I'd never have seen locally.
- **88 commits** before this post.
- **About 85,000 words** of READMEs. That's a lot of reading, but each one says what was measured,
  what failed and what I'd do differently.
- **Four blog posts**, including this one.

And one number from after the fact: on December 21, the weekly security scan from Day 13 failed. A
new busybox vulnerability had been fixed in Alpine's package repository, but no Node image had the
fix yet. The scan did exactly what it was built for, four days after the challenge was done.

## Four weeks, four lessons

**Week 1 (Days 1–7), foundations: measure, and be honest about the result.** Day 2 and Day 4 both
missed their targets, for the same reason: the sample apps are tiny, so the step being optimized
was never the slow part. Writing that down was more useful than tuning the numbers.

**Week 2 (Days 8–14), Kubernetes: "green" isn't "working".** Pods `Ready` but unreachable, `helm
install` saying `deployed` with zero pods, alert rules that exist but are never evaluated, a
NetworkPolicy fix that only "works" on a network plugin that ignores policies. The fix was always
to test what the user experiences.

**Week 3 (Days 15–21), automation and the cloud: the unhappy path is the actual job.** The happy
path of a deployment script is six commands; the rest handles failure. An autoscaler has to come
back down. A secrets setup has to survive rotation. An app has to stay healthy when one endpoint
is overloaded.

**Week 4 (Days 22–24), the platform: your environment decides more than your config.** User
namespaces, network isolation and file permissions all behaved differently on my Mac and on a
Linux runner. The same YAML is not the same system.

## Key takeaways

1. **A check you've never seen fail proves nothing.** This came up in every single post. Scanners
   that report clean on files they never read, a report that prints "Errors: 0" against 349,807
   errors, a login test against a database that trusts localhost. Mutation tests found most of
   them. If I could only keep one habit from the calendar, it would be this one.
2. **Run the reference solution, don't just read it.** On paper they all looked reasonable. Run,
   they reported `PASSED` on invalid code, blocked the DNS they were meant to allow, never called
   their rollback, scaled up and never down, and failed their own load test. They also got the
   structure right almost every time. Running them is how you find out which part is which.
3. **Run it where it will run.** Docker on macOS hides file ownership, bash 3.2 handles traps
   differently from 5.3, arm64 functions don't start on x86 runners, and OrbStack doesn't isolate
   networks the way Docker Engine does. Running every day in CI on Linux is how most of them
   showed up.
4. **Know what your tools can't check.** LocalStack doesn't enforce IAM, Checkov's severity filter
   needs an API key, Node's coverage skips unloaded files. Writing down what wasn't tested is part
   of an honest result.
5. **Write it down, mistakes included.** The "My mistakes" section was the most useful part of
   every README. Day 17 taught me that arm64 functions need an arm64 runner; Day 20 failed on
   exactly that, because I hadn't looked back. Notes only help if you read them again.

## What I'd do differently

- **Start with mutation tests on Day 1**, not in the second week. They found most of the checks
  that couldn't fail.
- **Run CI on Linux from the first commit of each day**, not as the last step. Too many red runs
  came from finding a platform difference at the very end.
- **Keep a running list of fixes** to check at the start of each day, instead of relying on memory.

## Advice for future participants

**Do:**

- Treat the reference solution as a second opinion and run it.
- Break your own solution on purpose before you call it done.
- Write down the numbers, especially when they miss the target.
- Use an emulator to avoid cost and risk, and dummy credentials as a safety net. One of my
  commands went to real AWS instead of LocalStack; only the dummy credentials made it harmless.

**Don't:**

- Don't trust a green check you haven't seen red.
- Don't skip a day because it "only" asks for configuration; Day 24 was all configuration and the
  most surprising of the calendar.
- Don't wait until the end to share. Writing these posts made me understand my own results better.

## What's next

- **Test what the emulator couldn't.** IAM, S3 access and CloudFront went untested on LocalStack.
  A small sandbox account with a budget alarm would close that gap for Days 17, 18 and 20.
- **Keep the scans running.** The weekly scan on Day 13 already proved its worth after the
  calendar ended.
- **Leave the notes where others can find them.** The bugs I found in the reference solutions are
  documented, with reproductions, in each day's README, for whoever does the calendar next.

## Thanks

Thanks to [DevOps Daily](https://devops-daily.com) for 25 well-chosen, well-sized challenges, and
for reference solutions that were wrong in such instructive ways. Everything I built is in
[the repository](https://github.com/floehden/advent-of-devops), one folder per day. If you did
Advent of DevOps too, I'd love to hear what surprised you.

---

*This post was written with AI assistance.*
