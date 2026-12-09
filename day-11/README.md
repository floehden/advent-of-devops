# Day 11 – Basic Observability

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-11>
> **Difficulty:** Intermediate · **Topic:** Prometheus/Grafana

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Days 8 to 10 got the app running on Kubernetes. Kubernetes can tell whether a pod is alive (the
probes), but not whether users are served well. Today the app gets **observability**: it reports
what it does, and the cluster collects and keeps that data so people can look at it and get
alerted when something goes wrong.

```text
          metrics (pull, every 15 s)              alerts
  app ──/metrics──▶ Prometheus ──rules──▶ Alertmanager ──▶ receiver (Slack, PagerDuty, ...)
   │                   │
   │ stdout (JSON)     └───────────────┐
   ▼                                   ▼
 /var/log/pods ──▶ Alloy ──push──▶ Loki ──▶ Grafana (dashboards, Explore)
```

Three questions, three tools:

- **Is it healthy, how fast, how many errors?** Numbers over time: metrics in Prometheus.
- **What exactly happened?** Single events with details: logs in Loki.
- **Does someone need to act?** Conditions on metrics that notify a person: alerts.

## Today's Challenge

### Scenario

Your application is running in Kubernetes, but you have no visibility into its health,
performance or behaviour. When something goes wrong, you're flying blind. Time to add
observability with metrics, dashboards and logs.

### Task

Set up basic observability for your Kubernetes application.

### Requirements

- [x] Deploy Prometheus for metrics collection
- [x] Deploy Grafana for visualization
- [x] Configure application metrics
- [x] Create basic dashboards
- [x] Set up centralized logging

### Targets

- [x] Prometheus collecting metrics
- [x] Grafana dashboards showing application health
- [x] Application exposing custom metrics
- [x] Logs aggregated and searchable
- [x] Basic alerts configured

### Sample app (from the page)

An Express app with `prom-client`: default Node.js metrics plus three custom ones, a histogram
`http_request_duration_seconds` and a counter `http_requests_total` (labels method, route,
status code), and a gauge `active_connections`. Endpoints `/metrics`, `/health`, `/`, `/api/data`
and `/api/slow` (2 s), each logging a line like `INFO: Data endpoint accessed`.

### Result and validation (from the page)

`helm install` of kube-prometheus-stack with
`prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false`, then `kubectl apply`
of the app, a ServiceMonitor and a PrometheusRule (their contents aren't shown). Port-forwards to
Grafana (`admin` / `prom-operator`) and Prometheus. The checklist: the demo-app target is UP,
`http_requests_total` has data, Grafana can query it, dashboards exist, Alloy and Loki pods run and
`{namespace="demo-app"}` returns logs, alert rules show up. A load loop (`/`, `/api/data`,
`/api/slow`, 100 times). Extras: a dashboard JSON and an Alertmanager config for Slack.

### Best practices (from the page)

| Do | Don't |
|---|---|
| Monitor what matters: user-facing metrics | Ignore scrape errors |
| Use labels wisely: no high cardinality | Over-alert (alert fatigue) |
| Set SLOs | Use unbounded labels |
| Create runbooks | Log sensitive data |
| Use dashboards | Skip health checks |
| Structure logs: JSON | |

## Key concepts

### Metrics: pulled, labelled, aggregated

The app keeps counters in memory and shows their current values on `/metrics` in a text format.
**Prometheus pulls** (scrapes) that page every 15 s from every pod and stores each value with a
timestamp. A **time series** is one metric name plus one combination of label values:

```text
http_requests_total{method="GET", route="/api/data", status_code="200"} 42
```

Three metric types matter here:

| Type | Example | Goes | Typical query |
|---|---|---|---|
| Counter | `http_requests_total` | only up (reset on restart) | `rate(...[5m])`: per second |
| Gauge | `http_requests_in_flight` | up and down | the value itself |
| Histogram | `http_request_duration_seconds` | counters per bucket (`le` = "less or equal") | `histogram_quantile(0.95, ...)` |

**Cardinality** is the number of series. Every new label value creates new series, and each series
costs memory in the app and in Prometheus. Labels must have a small, known set of values: route
patterns and status codes yes, user IDs, raw URLs or request IDs never (those belong in logs).

### The Prometheus Operator: monitoring as Kubernetes objects

kube-prometheus-stack installs Prometheus through the **Prometheus Operator**. Nobody edits
`prometheus.yml`; the operator builds it from custom resources:

| Resource | Says | Owned by |
|---|---|---|
| `ServiceMonitor` | scrape the pods behind Services with these labels, on this port | the app team, next to the app |
| `PrometheusRule` | these alert (and recording) rules | the app team |
| `Prometheus`, `Alertmanager` | the servers themselves | the platform (the chart) |

A Prometheus only picks up the ServiceMonitors and rules its **selectors** match. The chart's
default selector is the label `release: <helm release>`, which an app's objects usually don't
have. That's what the page's `serviceMonitorSelectorNilUsesHelmValues=false` is for, and it
needs a twin for rules.

### Alerts: rule, pending, firing, routed

A rule is a PromQL condition. When it becomes true, the alert is **pending**; when it has stayed
true for the rule's `for` duration, it's **firing** and Prometheus sends it to **Alertmanager**.
Alertmanager groups alerts, removes duplicates, silences and inhibits them, and **routes** them by
label to a receiver. When the condition is false again, the alert is **resolved**, and receivers
with `send_resolved` are told.

kube-prometheus-stack ships 134 alert rules (and 86 recording rules) for the cluster itself (`KubePodCrashLooping`,
`KubeDeploymentReplicasMismatch`, `NodeFilesystemSpaceFillingUp`, ...), plus **Watchdog**, an
alert that always fires: if it stops arriving somewhere, the alerting pipeline itself is broken.

### Logs: collected from the node, labelled, searched

Containers write to stdout; the kubelet stores that in `/var/log/pods/<namespace>_<pod>_<uid>/`.
**Alloy** (Grafana's collector, successor of Promtail) runs on every node, reads those files and
pushes them to **Loki**, with a few labels: namespace, pod, container, app. Loki only indexes the
labels, not the text; queries select streams by label and then filter the text:

```logql
{namespace="demo-app"} | json | level="warn"            # log lines
sum by (level) (rate({namespace="demo-app"} | json [5m])) # metrics from logs
```

Same rule as for metrics: labels with few values. The rest stays in the line, and JSON lines make
every field filterable at query time.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Route label | `req.route?.path \|\| req.path` | route pattern or `"unmatched"` | raw paths of 404s become series: 1,000 scanner requests = 9,000 series (measured) |
| `active_connections` | gauge, decremented on `finish` | `http_requests_in_flight`, decremented on `close` | it counts requests, not connections; `finish` never fires for aborted requests, the gauge only grows |
| Buckets | 0.1, 0.5, 1, 2, 5 | 5 ms … 5 s (10 buckets) | every fast request is "≤ 100 ms": p50 shows as 50 ms, whatever it really is |
| Logs | `console.log('INFO: ...')` | one JSON object per line, one request log per request | the page's own best practice; filterable by field in Loki |
| Errors | no endpoint fails | `/api/error` (500) | an error-rate alert that can never fire can't be tested |
| Rule selector | only `serviceMonitorSelectorNilUsesHelmValues=false` | also `ruleSelectorNilUsesHelmValues=false` | otherwise a PrometheusRule without the `release` label is ignored ([experiment](#experiments)) |
| Grafana password | `prom-operator` | random, from the Secret `monitoring-grafana` | the chart no longer sets a default; `prom-operator` doesn't work ([experiment](#experiments)) |
| Prometheus storage | chart default (emptyDir) | 5 Gi PersistentVolumeClaim, retention 2 days | with emptyDir every change to the Prometheus spec deletes all history ([found by accident](#what-the-tools-found)) |
| Control plane targets | chart defaults | scheduler, controller-manager, etcd, kube-proxy disabled | on kind they listen on 127.0.0.1: 4 targets down and alerts firing from minute one |
| Log collection | Alloy and Loki named, not configured | Alloy DaemonSet, Loki (Monolithic mode), Grafana data source | |
| Loki chart | – | `grafana-community/loki` | `grafana/loki` in the Grafana repo is no longer maintained (7.7.0, Loki 3.6); the chart moved |
| Alert receiver | Slack with `api_url: 'YOUR_SLACK_WEBHOOK'` | webhook to an in-cluster receiver that logs | the placeholder makes the whole config invalid; with the receiver the full path can be tested |
| Dashboard | JSON with `rows`, wrapped in `{"dashboard": ...}` | 15 panels in a ConfigMap next to the app, loaded by Grafana's sidecar | the page's JSON is the HTTP API format with the pre-2017 row layout ([experiment](#experiments)) |
| Access | port-forwards; Grafana and the app both on local port 3000 | `verify.sh` uses the API server's service proxy; one port-forward for Grafana | the page's port-forwards collide |

## Tools

| Tool | Version | Used for |
|---|---|---|
| kube-prometheus-stack | chart 94.6.0 | Prometheus Operator 0.95, Prometheus 3, Alertmanager, Grafana 13, kube-state-metrics, node-exporter |
| Loki | chart 21.6.6 (Loki 3.7.11) | log storage and queries |
| Alloy | chart 1.16.0 (Alloy 1.22.0) | log collection |
| Helm | 4.3.3 | installing the charts |
| kind | 0.33.0 (CI) / 0.34.0-alpha (local) | the cluster, node image Kubernetes 1.37.0 (pinned by digest) |
| promtool | 3.16.0 (image `prom/prometheus`) | rule syntax, unit tests for alerts, dashboard PromQL |
| amtool | 0.35.1 (image `prom/alertmanager`) | Alertmanager config and routing tests |
| alloy validate | 1.22.0 (image `grafana/alloy`) | Alloy config |
| kubeconform | 0.8.0 | manifests, incl. CRDs (schemas from datreeio/CRDs-catalog, pinned commit) |
| Trivy | 0.77.0 | misconfigurations in the manifests and the Dockerfile |
| shellcheck | 0.12.0 local, 0.11.0 CI | the scripts |

## How to verify

```bash
cd day-11
./test-static.sh                                   # no cluster: schemas, rules, routing, Alloy, dashboard
kind create cluster --config kind-config.yaml
./deploy.sh                                        # image, stack, app (~4 min)
./verify.sh                                        # checklist + alerts firing (~5 min)

# Look around
kubectl -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80        # http://localhost:3000/d/demo-app
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090
kubectl -n monitoring logs deploy/alert-receiver                         # notifications Alertmanager sent

kind delete cluster --name advent-day11
```

CI: [`.github/workflows/day-11-observability.yml`](../.github/workflows/day-11-observability.yml).
A `static` job (test-static.sh, Trivy, shellcheck) and a `deploy` job (kind, deploy.sh,
verify.sh).

## My solution

### Files

```text
day-11/
├── app/
│   ├── app.js                  # the page's app, fixed (see the table above), JSON logs, /api/error
│   ├── package.json            # express 4, prom-client 15
│   ├── package-lock.json
│   ├── Dockerfile              # as Day 8: npm ci --omit=dev, USER 1000
│   └── .dockerignore
├── k8s/                        # what the app team owns: kubectl apply -k k8s
│   ├── kustomization.yaml      # + the dashboard ConfigMap (configMapGenerator, label grafana_dashboard)
│   ├── namespace.yaml          # Pod Security "restricted"
│   ├── deployment.yaml         # Deployment (2 replicas) and Service (port "http")
│   ├── servicemonitor.yaml     # scrape port "http", /metrics, every 15 s
│   ├── prometheusrule.yaml     # DemoAppDown, DemoAppHighErrorRate, DemoAppHighLatency
│   └── dashboards/demo-app.json
├── monitoring/                 # what the platform owns
│   ├── kube-prometheus-stack.yaml  # selectors, storage, Alertmanager routing, Grafana + Loki data source
│   ├── loki.yaml               # Monolithic, filesystem, no caches/gateway/canary
│   ├── alloy.yaml              # DaemonSet, /var/log/pods -> Loki
│   └── alert-receiver.yaml     # webhook receiver that logs notifications (stand-in for Slack)
├── tests/alerts-test.yaml      # promtool unit tests for the alerts
├── kind-config.yaml
├── deploy.sh                   # build + load image, install the three charts, apply k8s/
├── test-static.sh              # 14 checks without a cluster
├── verify.sh                   # 29 checks on the cluster
└── README.md
```

### Design decisions

- **Platform and app separated.** `monitoring/` is installed once per cluster; `k8s/` is what an
  app team ships with the app: its ServiceMonitor, its alerts, its dashboard. The selectors in
  the stack's values allow that from any namespace.
- **Three alerts, all about users.** Is it reachable (`DemoAppDown`), do requests fail
  (`DemoAppHighErrorRate`, 5 %), are they slow (`DemoAppHighLatency`, p95 > 1 s). Pod-level
  problems (crash loops, replicas missing, OOM) are already covered by the stack's built-in rules,
  so they're not duplicated. Each alert has a severity, a summary with the value, and a
  [runbook](#runbooks).
- **`absent(up == 1)` instead of `up == 0`.** With the Deployment scaled to 0 there are no
  targets and no `up` series at all; `up == 0` has nothing to compare and stays silent. A unit test
  covers exactly that case.
- **Probes and scrapes excluded from the alert queries.** `/health` and `/metrics` are called every
  few seconds by the kubelet and Prometheus and always succeed. In the error ratio they'd count as
  user requests: in the unit test, 10 % failing user requests become 2 % with them, below the
  threshold.
- **`for: 1m`.** Short, so verify.sh can watch the alerts fire. Production values are 5 minutes or
  more: an alert that pages for a single slow minute teaches people to ignore it.
- **Log level and fields in the line, not in labels.** Alloy sets four labels (namespace, pod,
  container, app); the level, route and status are JSON fields, filtered with `| json`. Loki 3
  also detects the level by itself (`detected_level`). The request log has the route pattern, not
  the URL: no query strings (possible PII) and no scanner paths in the logs either.
- **Probes and scrapes not logged.** They're visible as metrics. As log lines they'd be 22 a minute
  per pod (readiness every 5 s, liveness every 10 s, scrape every 15 s), with no user in sight.
- **Alertmanager routes on `namespace`.** The demo-app alerts go to the receiver `demo-app-team`,
  everything else (the stack's own alerts, Watchdog) to `null`. The rules set `namespace` as an
  explicit label because `sum()` and `absent()` drop the labels of the series they aggregate.
- **No port-forwards in verify.sh, except for Grafana.** `kubectl get --raw
  /api/v1/namespaces/<ns>/services/<svc>:<port>/proxy/...` reaches Prometheus, Alertmanager, Loki
  and the app through the API server. Grafana needs a login, so it gets one port-forward on a free
  local port.
- **Versions pinned everywhere.** Charts in deploy.sh (test-static.sh reads them from there),
  images of promtool, amtool and alloy, the CRD schema commit, the node image digest.

### Runbooks

What to do when an alert fires. The alerts link here (`runbook_url`).

#### DemoAppDown

No demo-app target has been healthy for a minute: users get errors or timeouts.

1. `kubectl -n demo-app get deploy,pods`: are pods there and ready? If replicas is 0, someone
   scaled it down: scale it up.
2. Pods not running: `kubectl -n demo-app describe pod <pod>` (events: image pull, scheduling,
   OOMKilled), `kubectl -n demo-app logs <pod> --previous` (last crash).
3. Pods running but the target is down: Prometheus → Status → Targets shows the scrape error.
   Usually the port name in the ServiceMonitor doesn't match the Service, or `/metrics` fails.

#### DemoAppHighErrorRate

More than 5 % of user requests return 5xx.

1. Dashboard "Demo App" → "Requests per second by route and status": which route fails?
2. Logs of that route: `{namespace="demo-app"} | json | level="error"` in Grafana Explore.
3. Started with a deployment? `kubectl -n demo-app rollout history deploy/demo-app`, roll back
   with `kubectl -n demo-app rollout undo deploy/demo-app`.

#### DemoAppHighLatency

The slowest 5 % of requests take more than 1 s.

1. Dashboard → "p95 latency by route": one route or all of them?
2. All routes: look at "CPU per pod" (at the limit of 0.5 = throttled) and "Event loop lag"
   (something blocks the Node.js thread). Scale out or raise the limit.
3. One route: its dependency is slow. `/api/slow` takes 2 s by design, so heavy use of it alone
   fires this alert.

### Results

`./test-static.sh` (14 checks, no cluster, about 15 s with warm images):

```text
Manifests
  PASS k8s/ (kustomize) valid for Kubernetes 1.37.0, incl. ServiceMonitor and PrometheusRule (6 resources)
  PASS monitoring/alert-receiver.yaml valid
  PASS the three charts render with our values, output valid (kube-prometheus-stack 94.6.0, Loki 21.6.6, Alloy 1.16.0)
Alert rules
  PASS promtool check rules
  PASS promtool test rules: 7 scenarios (fires, stays quiet, absent targets, probes excluded)
  PASS every alert has severity, namespace, summary, runbook_url, and a runbook section in README.md
Alertmanager
  PASS amtool check-config
  PASS demo-app alerts go to demo-app-team
  PASS Watchdog goes nowhere (null), other alerts too
Alloy
  PASS alloy validate (syntax, component names, arguments)
Dashboard
  PASS valid JSON, uid demo-app
  PASS panel ids unique
  PASS every query uses the provisioned data sources (prometheus, loki)
  PASS every PromQL query of the dashboard parses (15 queries)
```

`./deploy.sh`: 3 min 39 s on a fresh kind cluster (most of it pulling images).
`./verify.sh` (29 checks; 304 s on a fresh cluster, most of it waiting for alerts; 187 s here,
rerun while the alerts of the previous run were still active):

```text
== Stack
  PASS all pods in monitoring are ready
  PASS Alloy collects logs on every node (DaemonSet: 1/1 ready)
  PASS Prometheus keeps its data on a PersistentVolume (survives pod restarts)
== 1. Prometheus scrapes the app
  PASS every demo-app pod is a target and UP
  PASS no scrape target of the stack is down
== 2. Custom metrics
  PASS http_requests_total counts the 20 requests to /api/data
  PASS histogram, in-flight gauge and default metrics (memory, event loop) exist
  PASS p95 latency of /api/slow is about 2 s (between buckets 1 and 2.5: 2.425 s)
  PASS unknown paths are counted as route="unmatched", not one series each (routes: / /api/data /api/error /api/slow /health /metrics unmatched)
== 3. and 4. Grafana: data sources and the dashboard
  PASS data source prometheus: Successfully queried the Prometheus API.
  PASS data source loki: Data source successfully connected.
  PASS Grafana queries Prometheus: http_requests_total (210 points)
  PASS dashboard "Demo App" loaded from the app's ConfigMap (15 panels)
  PASS every panel query runs without error
== 5. Logs in Loki
  PASS the app's JSON logs are searchable: 20 "Data endpoint accessed" lines
  PASS warnings of the slow endpoint (| json | level="warn"): 213 lines
  PASS the request log has the route, not the raw path: no "/wp-login.php" anywhere
  PASS centralized: logs of every namespace, not only the app's (demo-app kube-system local-path-storage monitoring)
== 6. Alerts
  PASS 3 alert rules loaded from the PrometheusRule
  PASS DemoAppHighErrorRate fires under load
  PASS DemoAppHighErrorRate reached Alertmanager, routed to the receiver demo-app-team
  PASS DemoAppHighErrorRate: the receiver was notified (latest notification: firing)
  PASS DemoAppHighLatency fires under load
  PASS DemoAppHighLatency reached Alertmanager, routed to the receiver demo-app-team
  PASS DemoAppHighLatency: the receiver was notified (latest notification: firing)
  PASS DemoAppDown fires when no pod is left (absent(), not up == 0)
  PASS DemoAppDown: the receiver was notified (latest notification: firing)
  PASS app scaled back: both targets UP again
  PASS DemoAppDown resolved, and the receiver was told (send_resolved)

All checks passed (187 s).
```

What the receiver got (`kubectl -n monitoring logs deploy/alert-receiver`), i.e. what would have
gone to Slack:

```json
{"receiver": "demo-app-team", "status": "firing", "alertname": "DemoAppHighLatency", "severity": "warning", "summary": "demo-app p95 latency above 1 s", "startsAt": "2026-12-09T13:49:03.703Z"}
{"receiver": "demo-app-team", "status": "firing", "alertname": "DemoAppDown", "severity": "critical", "summary": "No demo-app pod can be scraped", "startsAt": "2026-12-09T13:50:48.703Z"}
{"receiver": "demo-app-team", "status": "resolved", "alertname": "DemoAppDown", "severity": "critical", "summary": "No demo-app pod can be scraped", "startsAt": "2026-12-09T13:50:48.703Z"}
```

**CI** ([run 48329914642](https://github.com/floehden/advent-of-devops/actions/runs/48329914642)):
green after two pushes; `static` 39 s, `deploy` 8 min 4 s. The first run failed in the static job
(`permission denied` for the tool containers, see [What the tools found](#what-the-tools-found));
its deploy job already passed. On the runner verify.sh passes all 29 checks in 303 s on a fresh
kind cluster: the alerts fire, reach the receiver and resolve.

A log line as Loki stores it, with the labels Alloy set and the level Loki detected:

```text
{app="demo-app", container="demo-app", namespace="demo-app", pod="demo-app-6c6cf5694-489nx", service_name="demo-app", stream="stdout", detected_level="info"}
{"time":"2026-12-09T13:34:25.132Z","level":"info","msg":"Server started on port 3000"}
```

### Experiments

| Experiment | Result |
|---|---|
| The page's app, 1,000 requests to `/scan/1` … `/scan/1000` | **9,000 series** on `/metrics` (one counter and eight histogram series per path), 837 KB per scrape. Mine: 29 series, 12 KB |
| The page's app, 3 requests to `/api/slow` aborted after 0.3 s | `active_connections 4` afterwards (3 leaked + the scrape itself), and it never goes down. Mine: `http_requests_in_flight 1` |
| Requests of 2 ms, p50 with the page's buckets (promtool expression test) | **50 ms**: everything is in the first bucket (≤ 100 ms) and the quantile interpolates to its middle. With my buckets: 2.5 ms |
| The page's install command on kind (chart defaults + only the ServiceMonitor selector), after 3 minutes | 4 targets down (scheduler, controller-manager, etcd, kube-proxy: `connection refused`), `etcdInsufficientMembers` (critical) **firing**, 8 more alerts pending (`TargetDown` fires after 10 min, `Kube*Down` after 15). The demo-app targets are UP, but **0 of the 3 demo-app alert rules are loaded**: the PrometheusRule has no `release: monitoring` label |
| Grafana login `admin` / `prom-operator` (the page's default) | `401`. The chart generates a random password into the Secret `monitoring-grafana` |
| The page's dashboard JSON via the HTTP API (`POST /api/dashboards/db`) | Accepted. Grafana 13 migrates it on read (schemaVersion 42): the row becomes one panel "Request Rate" with no type and the default data source |
| The same JSON as a dashboard file (ConfigMap for the sidecar, or file provisioning) | Not loaded: `failed to load dashboard ... error="Dashboard title cannot be empty"`. A file holds the dashboard itself; `{"dashboard": ...}` is only the API's envelope |
| The page's Alertmanager config, as written (`amtool check-config`) | `FAILED: unsupported scheme "" for URL`: the placeholder `YOUR_SLACK_WEBHOOK` makes the whole config invalid |
| The same with a real Slack URL: `amtool config routes test alertname=Watchdog` | `slack`: the page's config replaces the chart's routes, and Watchdog (always firing by design) goes to the channel every 12 h (`repeat_interval`) |
| Validation step 5: `kubectl get pods -l app.kubernetes.io/name=alloy` / `=loki` | Both match with the charts used here (`alloy-stbb8`, `loki-0`) |

### What the tools found

- **kubeconform reported success for nothing.** Given `<(kubectl kustomize k8s)`, it printed
  `0 resource found in 0 file - Valid: 0` and exited 0. test-static.sh now writes the rendered
  manifests to a file and fails unless at least one resource was validated and none was skipped.
  A mutation test (typo `prot:` instead of `port:` in the ServiceMonitor) proved the check works:
  `additional properties 'prot' not allowed`.
- **A check passed with `NaN`.** The p95 of `/api/slow` was computed with `rate()` on a fresh pod.
  A series is born at its first scrape with the value it already has (here 3), so `rate()` sees
  no increase, the quantile is 0/0 = `NaN`, and `awk` compared the text "NaN" with 1.5 as strings.
  The check now uses the cumulative buckets, and `at_least` rejects anything that isn't a number.
  (The same effect on dashboards: the first requests of a new pod or route never show in a
  `rate()` graph.)
- **`check ... >/dev/null` hid the PASS lines** (the redirect applies to `check`, not to the
  command), the same mistake as on Day 8. Now `quiet <command>`, which shows the output only when
  the command fails.
- **`command -v promtool` found my own wrapper function** of the same name, which then called
  itself until bash crashed (`Segmentation fault: 11`). `type -P` only finds binaries on the PATH.
- **A bare `wait` hung verify.sh**: it waits for every background job, including the Grafana
  port-forward. Now it waits for the PIDs of the slow requests only.
- **First CI run: `promtool: error: stat rules.yaml: permission denied`.** The tool images run as
  `nobody`, and the work directory from `mktemp -d` is `0700` for the runner's user. Locally it
  passed because Docker Desktop on macOS doesn't enforce file owners on mounted directories. The
  containers now run as the calling user (`--user "$(id -u):$(id -g)"`).
- **Mutation tests for the static checks**: `up == 0` instead of `absent()`, probes in the error
  ratio's denominator, a typo in the Alloy config, a broken dashboard query, a wrong namespace in
  the Alertmanager route, a typo in the ServiceMonitor. All six fail the tests.
- **Trivy**: no HIGH or CRITICAL; 5 LOW (no `HEALTHCHECK` in the Dockerfile: Kubernetes probes
  instead; UID/GID ≤ 10000; no CPU limit on the receiver).
- **shellcheck**: clean (0.12.0). It flagged `grep -q` under `pipefail` (SC2337, the exit code
  depends on a race) and an `A && B || C` (SC2015); both rewritten.
- **Prometheus lost all its data after a `helm upgrade`.** After the experiment with the page's
  install, Grafana returned 8 data points instead of 496. The chart keeps the TSDB in an
  `emptyDir` unless `storageSpec` is set, and the upgrade (different resources) recreated the pod.
  Now a 5 Gi PersistentVolumeClaim; after `kubectl delete pod` the samples from before the restart
  are still there, and verify.sh checks that the claim is bound.
- **A rerun failed: "notification arrived at the receiver".** Alertmanager had the alert, but the
  receiver got nothing new. The previous run's `DemoAppHighErrorRate` (started 14:05) hadn't been
  sent as resolved yet when it fired again (14:12). Alertmanager deduplicates by label set: the
  receiver was already told "firing", so nothing is sent until `repeat_interval` (12 h). That's
  the right behaviour (no duplicate pages), and the check was wrong: it looked for a new line since
  the run started. It now checks that the receiver's *latest* notification for the alert says
  firing (and, for DemoAppDown, then resolved). Rerun immediately while the alerts were still
  active: passes.
- **The demo-app target appears ~1.5 minutes after `kubectl apply`**: operator → config Secret →
  config reloader → Prometheus. verify.sh waits up to 3 minutes for it.

### Comparison with the reference solution

The page's result section shows the commands, not the ServiceMonitor, PrometheusRule or
deployment it applies, so the comparison covers what is shown:

| | Reference | Mine |
|---|---|---|
| Stack | kube-prometheus-stack | the same, plus Loki and Alloy (named in the checklist, not installed by the page) |
| Selectors | ServiceMonitor only | ServiceMonitors, PodMonitors and rules: without the last one the alerts are silently missing (experiment above) |
| Control plane targets on kind | enabled: alerts from minute one | disabled, with the reason in the values file |
| Metrics in the app | raw paths as labels, a gauge that leaks, coarse buckets | route patterns, `http_requests_in_flight` on `close`, 10 buckets |
| Logs | `INFO: ...` strings | JSON lines; level, route, status filterable with `\| json` |
| Dashboard | API envelope, one panel in a legacy row; not loadable as a file | 15 panels (golden signals, latency per route, pods, alerts, logs) in a ConfigMap next to the app |
| Alerts | "Should see configured rules" | 3 rules with runbooks, unit-tested, seen firing, routed, received and resolved |
| Alertmanager | Slack, placeholder URL (invalid), Watchdog to Slack, `group_by: cluster` (a label that doesn't exist here) | routing by namespace, Watchdog to `null`, webhook receiver for tests |
| Access | port-forwards, two of them on port 3000 | API server service proxy; one port-forward for Grafana |
| Validation | manual: open pages, look | `verify.sh`: 29 checks, including every dashboard query through Grafana |

The load loop from the page (`/`, `/api/data`, `/api/slow`, 100 times) makes every third request
take 2 s. That puts p95 at 2 s, so a latency alert at 1 s fires. That's correct: the loop
simulates users who wait.

### Learnings

- **An alert that never fires looks exactly like an alert that isn't there.** The page's install
  ignores the PrometheusRule, and nothing complains. Only seeing an alert fire (and arrive) proves
  the pipeline; that's why verify.sh drives traffic until it does.
- **`up == 0` can't see a missing target.** No pods, no target, no series. `absent(up == 1)`
  covers "zero healthy", whatever the reason.
- **Cardinality is a security issue too.** With raw paths as labels, anyone who can send requests
  decides how many series the app and Prometheus keep: 1,000 requests, 9,000 series.
- **Histograms are only as precise as their buckets.** With the page's buckets every fast request
  is "50 ms". Put buckets where the interesting values are.
- **`rate()` needs two samples of a series.** The first increments of a new series are invisible;
  the first scrape just sets the baseline.
- **Defaults are made for real clusters.** On kind the control plane isn't reachable and the stack
  alerts about that; on EKS/GKE/AKS it's not visible at all. Decide per cluster instead of living
  with permanently firing alerts.
- **Alertmanager tells a receiver about state changes, not about every evaluation.** An alert
  that keeps firing, or fires again before its resolution went out, produces no new message.
  Testing "a message arrived" has to account for that.
- **Logs and metrics answer different questions.** Metrics say *that* 25 % fail; logs say *which*
  requests and why. JSON lines make the second question a query instead of a grep.
- **Monitoring needs its own durability.** The stack's defaults keep Prometheus data in an
  `emptyDir`: one upgrade and the history needed to investigate yesterday's incident is gone.
- **Even the test tools need tests.** kubeconform passing with zero resources and a `NaN` that
  passed a numeric check would both have hidden real failures. Mutation tests (break it on
  purpose, see the test fail) are cheap and caught both kinds.

## Resources

- [kube-prometheus-stack chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack)
- [Prometheus Operator: ServiceMonitor, PrometheusRule](https://prometheus-operator.dev/docs/developer/getting-started/)
- [Prometheus: metric types](https://prometheus.io/docs/concepts/metric_types/),
  [histograms and summaries](https://prometheus.io/docs/practices/histograms/),
  [naming and labels](https://prometheus.io/docs/practices/naming/)
- [Prometheus: unit testing rules](https://prometheus.io/docs/prometheus/latest/configuration/unit_testing_rules/)
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/)
- [prom-client](https://github.com/siimon/prom-client)
- [Loki deployment modes](https://grafana.com/docs/loki/latest/get-started/deployment-modes/),
  [LogQL](https://grafana.com/docs/loki/latest/query/)
- [Grafana Alloy: collect Kubernetes logs](https://grafana.com/docs/alloy/latest/collect/logs-in-kubernetes/)
- [grafana-community Helm charts](https://github.com/grafana-community/helm-charts)
- [Google SRE book: the four golden signals](https://sre.google/sre-book/monitoring-distributed-systems/)
