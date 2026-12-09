# Advent of DevOps 2026: From Kubernetes to Observability, Days 8–12

*December 12, 2026 · Days 8–12 of 25 · [Code and notes for every day](../README.md) · [Part 1: the first seven days](2026-12-07-advent-of-devops-first-quarter.md) · [Also on Medium](https://medium.com/@florian.loehden/9365cb2ab704)*

Twelve days into [Advent of DevOps](https://devops-daily.com/advent-of-devops) by DevOps Daily, I
have touched more tools than in some whole courses:

- Docker and GitHub Actions,
- Terraform/OpenTofu, LocalStack and Checkov,
- Kubernetes and Helm,
- Prometheus, Grafana, Loki and Alloy,
- and, on Day 12, the oldest tools of all: `grep`, `awk`, `sed` and `jq`.

That breadth is the best thing about the calendar. DevOps isn't one technology, it's the space
between many of them, and that's exactly where most of the problems hide:

- the container that works until Kubernetes stops it,
- the chart that says "deployed" while no pod runs,
- the alert rule that exists but was never loaded.

You only meet those problems when you use several tools together, and a daily challenge makes you
do exactly that, in small portions, one door at a time.

[The first article](2026-12-07-advent-of-devops-first-quarter.md) covered Days 1–7: containers,
CI/CD and Infrastructure as Code. This one covers the next five days, where the app finally got
somewhere to run, and then got watched.

## Why a calendar works for learning a broad field

**Small portions, but real ones.** Each day is one focused problem: deploy an app, fix a pod, write
a chart. That fits next to a normal workday. But the problems are real enough that the interesting
part is never the happy path. It's the "why does this behave like that?" that comes after.

**Each day builds on the last.** The demo app I deployed on Day 8 is the one I wrapped in a Helm
chart on Day 10 and instrumented on Day 11. Its logs became the topic of Day 12. Each tool
becomes the foundation for the next one, so you learn how the pieces connect, not just how each one
works on its own.

**You compare yourself with a reference.** Every challenge page reveals a reference solution at
the end. Comparing mine with it was again the most valuable step of every day. Sometimes it showed
me something I'd missed. More often in this stretch, running the reference showed where it breaks,
and finding out *why* taught me more than the happy path did.

**Even if you solve it with the assistance of AI you can still learn a lot and get fascinating ideas
and insights.** I work through the calendar with an AI assistant. Writing YAML isn't where the
learning is. It's in questions like these:

- Why did 30 of 30 requests hit the same pod?
- Why does a container exit with code 0 in a crash loop?
- Why does an alert pipeline work on a Mac and stay silent on Linux?

Those questions still need someone to ask them, to measure, and to understand the answer.

## Days 8–12 at a glance

| Day | Challenge | Topic | Headline result |
|---|---|---|---|
| 8 | [Deploy a Small App on Kubernetes](../day-08/) | Kubernetes | **0 of 360** requests failed during a rolling update; pod deletion 31 s → 6 s |
| 9 | [Fix a Failing Pod](../day-09/) | Kubernetes | 4 root causes, one of them invisible in `kubectl get pods`; requests 8 CPUs → 10m |
| 10 | [Wrap the App in a Helm Chart](../day-10/) | Helm | 3 environments from one chart; a schema that rejects typos; upgrade and rollback tested |
| 11 | [Basic Observability](../day-11/) | Prometheus/Grafana/Loki | 3 alerts seen firing, routed, received and resolved; 29 automated checks |
| 12 | [Log Parsing](../day-12/) | grep/awk/jq | 1 million log entries in ~10 s; the reference script reports a **210 %** error rate |

Every day has a verification script that runs locally and in GitHub Actions against a real
[kind](https://kind.sigs.k8s.io/) cluster. Nothing counts as done until CI has deployed it and
checked it.

## Day by day

### Day 8: Deploy a small app on Kubernetes

The container from the first week moves to Kubernetes: a Deployment with three replicas, a
Service, a ConfigMap and health checks. Getting the pods running took minutes. Proving that each
promise actually holds took the rest of the day: load balancing, self-healing, scaling,
liveness restarts and rolling updates without failed requests.

The zero-downtime part needed the app's cooperation. Without a short `preStop` delay, 3 of about
400 requests failed on every rollout: the pod stopped before every node had stopped sending it
traffic. Node.js as PID 1 also ignores `SIGTERM` (the same lesson as Day 5, now in Kubernetes), so
deleting a pod took the full 30 s grace period. With a signal handler it takes 6 s.

The first CI run failed the load-balancing check: 30 of 30 requests reached the same pod. The
pods were Ready, but kube-proxy hadn't programmed the other two yet. "Ready" and "reachable through
the Service" are a moment apart.

Running the reference showed something I wouldn't have guessed: `preStop` also runs when the
kubelet restarts a container after failed liveness probes. With a 15 s sleep and an app that
ignores `SIGTERM`, a broken pod took **60 seconds** to restart, and kept receiving traffic the
whole time.

### Day 9: Fix a failing pod

A broken nginx Deployment with problems hidden behind each other. Kubernetes shows them one at a
time, because each failing stage hides the next:

1. `ErrImagePull`: a tag that doesn't exist. There are no logs, because nothing ever ran. The events
   have the answer.
2. `Pending`: 8 CPUs requested for nginx. On my 10-CPU kind node, the first pod fit. It only failed
   during the rollout, when old and new pods both needed 8 CPUs. On GitHub's 4-CPU runner, this
   was the *first* problem. Same manifest, two clusters, two different first symptoms.
3. `CrashLoopBackOff` with **exit code 0**: nothing crashed. The liveness probe asked port 8080
   for `/health`; nginx listens on 80 and has no `/health`. The kubelet killed a healthy process
   every 30 seconds. An ephemeral debug container with `netstat` found the real port without
   touching the Deployment.
4. A Service `targetPort` of 3000. The pod was `Running` and `Ready`, and every request failed.
   This one only shows up when you actually send a request.

The reference named the fourth bug in its fixed manifest but not in its explanation. Its "Issue 2"
fix wouldn't have worked either: port 3000 and `/health`, neither of which exists in the image. My
measured fix requests 10m CPU and 16 Mi. Actual usage was 1m CPU and 2 Mi, 1/8000 of what the
broken manifest asked for.

### Day 10: Wrap the app in a Helm chart

One chart, three environments (dev, staging, prod), each values file holding only what differs:
11 to 30 lines instead of copies of 260 lines of manifests. On top, a values schema with
`additionalProperties: false`. Without it, a typo like `replicacount: 3` is silently ignored:
Helm merges unknown keys and no template ever reads them.

The most useful finding came from the page's own checklist. `helm upgrade --set replicaCount=2`
without the `-f` file passes its check ("replicas should be 2") and quietly throws away the
entire dev values file. The app's name changed, every pod was replaced, and `helm get values`
showed a single key. Helm doesn't remember your `-f` files.

The reference chart sets `serviceAccount.create: true`, but no template creates the
ServiceAccount. The ReplicaSet can't create a single pod, and `helm install` still reports
`STATUS: deployed`. Its prod values set `replicaCount: 5` next to an enabled autoscaler, which
makes the 5 dead config. "Deployed" doesn't mean running; a `helm test` hook in the chart checks
what users actually get.

### Day 11: Basic observability

The biggest day so far: kube-prometheus-stack (Prometheus, Alertmanager, Grafana), Loki for logs,
and Grafana Alloy collecting them from every node. The app got real metrics (a request counter, a
latency histogram, an in-flight gauge), JSON logs, a 15-panel dashboard deployed as a ConfigMap
next to it, and three alerts with runbooks and unit tests in `promtool`.

The verification script doesn't stop at "the rule exists". It drives traffic until the alerts
fire, then checks that Alertmanager routed them to the right receiver and the receiver got the
notification. Then it scales the app to zero and back, to see `DemoAppDown` fire and resolve.

This is where running the reference paid off most:

- **Its alerts were never loaded.** The PrometheusRule lacked the label the chart's default
  selector expects. Nothing complains: an alert that never fires looks exactly like an alert that
  isn't there.
- **Its metrics used raw paths as labels.** 1,000 requests to different URLs produced **9,000
  time series**. Cardinality is a security problem too: anyone who can send requests decides how
  much memory your Prometheus needs.
- **Its Alertmanager config was invalid as written**, because of a placeholder URL. With a real
  one, the always-firing Watchdog alert would go to Slack every 12 hours.
- **The chart's defaults keep Prometheus data in an `emptyDir`.** One `helm upgrade` and the
  history was gone. Now it uses a PersistentVolume, and the script checks it.

My own test tools needed tests too:

- kubeconform reported success after validating **zero** resources.
- A latency check passed with `NaN`, because `awk` compared "NaN" with 1.5 as strings.

Mutation tests caught both: break something on purpose and make sure the test fails.

### Day 12: Log parsing

After a day of Loki, a day without it: two scripts that turn a plain-text or JSON log into a
report (errors, request percentiles, slow queries, anomalies), using only `grep`, `awk`, `sed` and
`jq`. The hard part is everything that makes one-liners lie:

- **Lines aren't entries.** Stack-trace lines got counted as log levels.
- **Text isn't fields.** "ERROR" in a URL path was counted as an error.
- **One average over different things means nothing.** Database queries mixed into request
  durations put the average at 192 ms, for requests that took 68 ms.

Time zones, CRLF line endings and broken JSON lines come on top. The scripts pass the same 50 tests
with four different awks (macOS, gawk, mawk, busybox), on macOS's bash 3.2 and with jq 1.6, and
process a million entries in about 10 seconds. Getting there meant measuring instead of guessing:

- The slow part wasn't the timestamp conversion I suspected. It was a sort I had written in awk:
  27 of 41 seconds.
- In jq, `join` and `index` were slower than the `gsub` they were meant to avoid.

Then I ran the reference scripts. On the page's own ten-line sample:

- they count 12 log lines (the page's expected output says 10),
- they report an average response time of 1,095 ms, because "timeout after 5000ms" in an error
  message is read as a duration,
- the JSON script reports an error rate of **210 %**, because `wc -l` counts the lines of
  pretty-printed jq output.

On a million entries, its report is 285,506 lines long. One of the published one-liners computes
"P95" as **2025**: it picks up the year from the timestamp.

The reference scripts are short and readable, and the page's LogQL section is a nice bridge back
to Day 11. But the numbers they print are wrong, and nothing in the scripts would ever tell you.

## What came up more than once

### 1. "Green" is not "working"

This was the theme of the week. Every tool reported success at some point while something was
broken:

- pods `Ready` but not reachable yet (Day 8),
- a pod `Running` and `Ready` behind a Service that points at the wrong port (Day 9),
- `helm install` saying `deployed` with zero pods (Day 10),
- alert rules that exist but are never evaluated (Day 11),
- a report that prints confident numbers that are wrong (Day 12).

The fix was always the same: test what the user experiences. Send a request, make the alert fire,
compare the numbers with a sample you counted by hand.

### 2. Test your tests

A check that can't print FAIL looks exactly like one that passes. I made the same mistake three
times this week: `check ... >/dev/null` silences the check, not the command inside it. On top of
that, kubeconform validated nothing, `NaN` passed a numeric comparison, and a log check only worked
on pods that were seconds old. Mutation tests are cheap and caught all of these. Watching every
check fail at least once is now part of the routine.

### 3. Your environment is part of the bug

Several bugs only existed in one environment:

- 8 CPUs fit on my laptop's kind node and stayed `Pending` on GitHub's runner (Day 9).
- Docker Desktop on macOS doesn't enforce file ownership on mounted directories, so a test passed
  locally and failed in CI with `permission denied` (Day 11).
- macOS grep flushes output to a pipe right away; GNU grep buffers it, so a real-time alert
  pipeline never fired on Linux (Day 12).
- jq's `trim` doesn't exist in the jq that Ubuntu 24.04 ships (Day 12).

Running everything in CI, and on more than one platform, found each of these before a user would
have.

### 4. Defaults are made for someone else's cluster

kube-prometheus-stack's defaults are good for a managed cloud cluster. On kind they alert about an
unreachable control plane from minute one and keep metrics in an `emptyDir`. Helm 4 doesn't wait for
pods by default. Grafana's well-known default password is no longer the default. In the first week,
the lesson was that defaults are what actually runs. This week added: check *whose* defaults they
are.

### 5. Run the reference, don't just read it

In the first week I mostly read the reference solutions. This week I ran them, and that changed
the comparison. On paper, the reference manifests, chart and scripts all look reasonable. Run, they:

- reference an image that doesn't exist (Day 8),
- fail to create a single pod (Day 10),
- never load their alerts (Day 11),
- report a 210 % error rate (Day 12).

They also got a lot right: the rollout strategy, the Helm checksum pattern, the simplicity of the
scripts. Running them is how you find out which part is which.

## What's next

The next stretch moves to security and networking:

- a security scan (Day 13),
- networking debugging in Kubernetes (Day 14),
- a Bash scripting day (Day 15),
- autoscaling (Day 16): the HPA I deliberately left out on Day 8 finally gets its day.

Then it leaves the cluster for a while: serverless on AWS Lambda and a static site on S3 and
CloudFront.

If you want to follow along, everything is in
[the repository](https://github.com/floehden/advent-of-devops). Each day's folder has the challenge,
the concepts, my solution, the measurements, what the tools found, and the comparison with the
reference. And if you're doing Advent of DevOps yourself, I'd love to hear what surprised you.

---

*This post was written with AI assistance.*
