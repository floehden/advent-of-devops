# Day 16 – Autoscaling

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-16>
> **Difficulty:** Intermediate · **Topic:** Kubernetes

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Two replicas are too few at peak and too many at night. A **HorizontalPodAutoscaler** (HPA) changes
the replica count of a Deployment based on a metric. Today there are two, each with its own
metric pipeline:

```
CPU                                          requests per second
───                                          ───────────────────
kubelet ──► metrics-server                   app /metrics ──► Prometheus ──► prometheus-adapter
               │ metrics.k8s.io                                                │ custom.metrics.k8s.io
               ▼                                                               ▼
        web-app-hpa (CPU 50%)                                 metrics-app-hpa (10 req/s per pod, CPU 70%)
               │                                                               │
               ▼                                                               ▼
        web-app: 2 … 10 pods                                  metrics-app: 2 … 10 pods
```

The goal isn't only "it scales": it's that it scales **for the right reason, without failed
requests, and comes back down**. `verify.sh` puts load on both at once and checks all of that.

## Today's Challenge

### Description

Your application experiences variable load throughout the day. During peak hours, pods are
overwhelmed. During off-hours, you're wasting resources. Configure autoscaling to automatically
adjust pod count based on demand.

### Task

Configure Horizontal Pod Autoscaler for a Kubernetes application.

### Requirements

- Set up metrics server
- Configure HPA based on CPU usage
- Add custom metrics scaling
- Test scaling behavior
- Monitor scaling events

### Targets

- [x] HPA configured and active
- [x] Pods scale up under load
- [x] Pods scale down when idle
- [x] Metrics server running
- [x] Scaling thresholds optimized

### Sample app (from the page)

[page/app.yaml](page/app.yaml): namespace `autoscale-demo`, a Deployment `web-app` with 2 replicas of
`nginx:alpine` (requests 100m CPU / 128Mi, limits 200m / 256Mi) and a ClusterIP Service on port 80.

### Result and validation (from the page)

Apply the app and `hpa-cpu.yaml`, start a busybox load generator, watch the HPA go from `0%/50%` to
`85%/50%` and 2 → 4 replicas, delete the load generator, and after 5+ minutes watch it come back to 2.
The checklist:

1. metrics-server Deployment available
2. `kubectl top nodes` and `kubectl top pods` show data
3. `kubectl get hpa` shows current/target metrics
4. resource requests are set
5. under load, replicas > `minReplicas`
6. 5+ minutes after the load, replicas back at `minReplicas`

The page's best practices: set requests, use stabilization windows, monitor scaling events, test
scaling, set a sensible min/max, use multiple metrics; don't scale too quickly, don't use tiny
targets, don't ignore costs.

## Key concepts

### How the HPA computes a replica count

Every 15 seconds, for each metric:

```
desired = ceil( current replicas × current value / target value )
```

Two CPU pods at 73% against a target of 50% → `ceil(2 × 73 / 50) = ceil(2.92) = 3`. Then:

- **Tolerance:** if `current / target` is within 10% of 1.0, nothing happens. 55% against 50% is
  exactly 1.10, so no scale-up (measured below).
- **Several metrics:** each gives a count, and the HPA takes the **largest**.
- **Not-ready pods:** during scale-up, pods that aren't ready yet count as 0% CPU, so a scale-up
  doesn't immediately count itself as "load solved".

### Utilization is a percentage of the request

`averageUtilization: 50` means 50% of the container's **CPU request**, here 50m of 100m. Without a
request there is no 100%, and the HPA can't compute anything (`missing request for cpu`). One
surprise: a container with a **limit but no request** gets its limit as its request. The HPA then
keeps working, but against 200m instead of 100m (measured below).

### Behavior: fast up, slow down

```yaml
behavior:
  scaleDown:
    stabilizationWindowSeconds: 300   # use the highest recommendation of the last 5 minutes
    policies: [{type: Percent, value: 50, periodSeconds: 60}]   # then remove at most half per minute
  scaleUp:
    stabilizationWindowSeconds: 0     # react to the current value
    policies:                         # per minute: double, or add 4 pods …
      - {type: Percent, value: 100, periodSeconds: 60}
      - {type: Pods,    value: 4,   periodSeconds: 60}
    selectPolicy: Max                 # … whichever is more
```

The stabilization window is what stops flapping: a short dip in load doesn't remove pods that are
needed again a minute later.

### Where the metrics come from

The HPA doesn't scrape anything itself. It reads three APIs:

| API | Served by | Metric type in the HPA |
|---|---|---|
| `metrics.k8s.io` | metrics-server (CPU and memory from the kubelets) | `Resource` |
| `custom.metrics.k8s.io` | an adapter, here prometheus-adapter | `Pods`, `Object` |
| `external.metrics.k8s.io` | an adapter (e.g. KEDA) | `External` |

So "scale on requests per second" needs a whole pipeline: the app counts its requests, Prometheus
scrapes them, prometheus-adapter turns `http_requests_total` into a per-pod rate and serves it under
the custom metrics API. If any link is missing, the HPA reports `FailedGetPodsMetric`.

### One HPA per workload, and a missing metric blocks scale-down

- **Two HPAs on the same pods** both get `ScalingActive=False` with reason `AmbiguousSelector`, and
  **neither scales anymore**, not even the one that worked before.
- **One metric missing out of several:** the HPA still scales **up** if another metric says so, but
  never **down**, because it can't rule out that the missing metric would need more pods.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Cluster | any | kind, control plane + worker, Kubernetes 1.37 | local, same as CI |
| metrics-server | `latest/download/components.yaml`, then `kubectl patch` | [metrics-server/](metrics-server/): v0.9.1 pinned, the same patch as a kustomization | reproducible; `latest` can change under you |
| web-app | no probes | [k8s/app.yaml](k8s/app.yaml): readiness probe, `preStop` pause | without the probe, scale-up caused `connection refused` (measured) |
| CPU HPA | [page/hpa-cpu.yaml](page/hpa-cpu.yaml) | [k8s/hpa-cpu.yaml](k8s/hpa-cpu.yaml): same spec | the page's values work |
| Custom metric | app code + an HPA; no Prometheus, no adapter | Prometheus 31.2.0 + prometheus-adapter 5.4.4 ([monitoring/](monitoring/)), a deployed [app/](app/), and its own HPA | otherwise the metric never reaches the HPA |
| Custom-metric HPA | on **web-app** (nginx, which has no such metric), target 1000 req/s | on **metrics-app**, the app that exports it, target 10 req/s per pod | a target the test load can reach |
| Memory and multi-metric HPA | three HPAs for web-app | one HPA per Deployment | several HPAs on one Deployment disable each other (measured) |
| Load | busybox `wget` loop, or `ab -n 100000 -c 100` | k6 at a fixed request rate, as a pod ([load/](load/)) | the busybox loop barely loads nginx; ab stops at the first refused connection |
| Checklist | commands to run by hand | [verify.sh](verify.sh), plus mutations in CI | checks that it scales, and that the checks can fail |

## Tools

| Tool | Version | For |
|---|---|---|
| kind | 0.34 local, 0.33 CI | the cluster (Kubernetes 1.37) |
| kubectl | 1.37 | everything |
| metrics-server | 0.9.1 | CPU and memory metrics |
| Helm | 4.3 | Prometheus and prometheus-adapter |
| Prometheus (chart) | 31.2.0 | scrapes the app's `/metrics` |
| prometheus-adapter (chart) | 5.4.4 | serves `http_requests_per_second` |
| Node.js, Express, prom-client | 26, 5.3, 15.1 | metrics-app |
| k6 | 2.4.0 | load at a fixed rate |
| shellcheck, kubeconform | 0.12.0, 0.8.0 | scripts, manifests |

## How to verify

```bash
cd day-16
./setup.sh               # kind cluster, metrics-server, Prometheus, adapter, both apps and HPAs (~3 min)

kubectl top pods -n autoscale-demo
kubectl get hpa -n autoscale-demo
kubectl get --raw "/apis/custom.metrics.k8s.io/v1beta1/namespaces/autoscale-demo/pods/*/http_requests_per_second" | jq '.items[] | {pod: .describedObject.name, value}'

./verify.sh --static     # 13 checks, seconds
./verify.sh              # plus load, scale-up and scale-down: ~12 minutes

# watch it while verify.sh runs
kubectl get hpa -n autoscale-demo --watch
kubectl describe hpa web-app-hpa -n autoscale-demo     # events: SuccessfulRescale and why

./setup.sh down
```

---

## My solution

### Files

| File | What |
|---|---|
| [kind-config.yaml](kind-config.yaml) | the cluster, node image pinned |
| [metrics-server/kustomization.yaml](metrics-server/kustomization.yaml) | metrics-server v0.9.1 with `--kubelet-insecure-tls` (kind's kubelet certificates are self-signed) |
| [k8s/app.yaml](k8s/app.yaml) | the page's web-app with a readiness probe and a `preStop` pause |
| [k8s/hpa-cpu.yaml](k8s/hpa-cpu.yaml) | the CPU HPA, identical to the page's |
| [app/](app/) | metrics-app: Express + prom-client, `/`, `/cpu`, `/health`, `/metrics`; Dockerfile (non-root) |
| [k8s/metrics-app.yaml](k8s/metrics-app.yaml) | metrics-app Deployment and Service, and its HPA: `http_requests_per_second` 10 per pod **and** CPU 70% |
| [monitoring/](monitoring/) | Helm values: Prometheus (server only, 15 s scrapes) and the adapter rule |
| [load/k6.js](load/k6.js), [load/k6-run.sh](load/k6-run.sh) | k6 at a constant request rate, run as a pod in the cluster |
| [setup.sh](setup.sh) | builds everything; safe to run again |
| [verify.sh](verify.sh) | the checklist, automated |
| [page/](page/) | the page's files unchanged, for the experiments and the comparison |

### How the custom metric gets to the HPA

1. **The app counts.** `http_requests_total{method, route, status_code}`, with the route pattern
   (`/cpu`), never the raw URL. `/metrics` and `/health` aren't counted: scrapes and probes aren't
   load.
2. **Prometheus scrapes** every pod with the annotation `prometheus.io/scrape: "true"` and adds the
   labels `namespace` and `pod`.
3. **prometheus-adapter** has one rule ([values](monitoring/prometheus-adapter-values.yaml)):
   ```yaml
   seriesQuery: 'http_requests_total{namespace!="",pod!=""}'
   name: {matches: "^(.*)_total$", as: "${1}_per_second"}
   metricsQuery: 'sum(rate(<<.Series>>{<<.LabelMatchers>>}[1m])) by (<<.GroupBy>>)'
   ```
   The `namespace` and `pod` labels map the series to Kubernetes objects; the HPA asks for
   `pods/http_requests_per_second` in its namespace and gets one value per pod.
4. **The HPA** averages them and compares with `averageValue: "10"`.

One catch: a labeled counter in prom-client has **no series at all until it's first incremented**.
Without traffic, the adapter finds nothing and the HPA shows `<unknown>`. So the app creates the
series of its routes with `inc(…, 0)` at start.

### Design decisions

- **One HPA per Deployment, with several metrics in it** instead of one HPA per metric.
- **metrics-app scales on requests per second and CPU.** Requests per second reacts to load that
  doesn't cost much CPU; CPU covers expensive requests (`/cpu`). The higher of the two counts wins.
- **The page's behavior values, unchanged.** I first used 15 s scale-up periods, but had no
  measurement that justified the difference.
- **Readiness probe and `preStop`.** A new pod only gets traffic once it answers; a pod being
  removed keeps serving for 5 s while its endpoint is removed everywhere.
- **Load at a fixed rate.** With k6's constant-arrival-rate, "50 requests per second" is what I set,
  however fast the app answers. A loop like the page's busybox one sends fewer requests the slower
  the app gets.
- **metrics-server with `--kubelet-insecure-tls`** only because kind's kubelet certificates aren't
  signed by the cluster CA. On a real cluster, sign the kubelet certificates instead.

### Results

All on the local kind cluster (10 CPUs). Times are from the start of the load. The experiments
before the `verify.sh` run used scale-up periods of 15 s instead of the page's 60 s; scale-down was
always as on the page.

**metrics-server.** `kubectl top` had data about 20 s after the install. A new HPA shows
`<unknown>/50%` for about 45 s, then `0%/50%`. nginx uses 7Mi of its 128Mi memory request (5%),
so a memory HPA at 70% would never scale it.

**The page's load generator doesn't load nginx.** The busybox `wget` loop kept the nginx pods at
6–7m CPU, 6–7% of the request: no scaling. The busybox pod itself used 154m. The page's `85%/50%`
isn't reproducible with it.

**CPU scale-up and scale-down** (`ab -c 50`, the page's app without a probe):

| Time | CPU | Replicas | Why |
|---|---|---|---|
| 0 s | 200% | 2 | load starts; desired `ceil(2 × 200/50) = 8` |
| < 45 s | | 6 | first step capped at +4 pods |
| load ends | | 6 | |
| +5 min 16 s | | 3 | stabilization window over, at most −50% per minute |
| +6 min 16 s | | 2 | `minReplicas` |

ab stopped after 337,207 requests with `apr_socket_recv: Connection refused (111)`: a new pod got
traffic before nginx was listening.

**The readiness probe, measured.** k6, 1,500 requests/s, a new connection per request, scale-up
2 → 3:

| | failed requests |
|---|---|
| page's app (no probe) | **24 of 180,001**, `connect: connection refused` |
| mine (readiness probe) | **0 of 179,790** |

**Tolerance.** At 1,500 requests/s over reused connections, CPU stayed at 47–55%. That's within
10% of the target, so no scale-up. At 3,000 requests/s both scaled 2 → 4 with 0 failed requests.

**Keep-alive.** Right after a scale-up, the new nginx pod had 23m CPU, the old ones about 74m. A new
pod only gets connections opened after it's ready; it evened out after about 45 s.

**Custom metric**, k6 at 50 requests/s to metrics-app (target 10 per pod):

| Time | Measured (per pod) | Desired | Replicas |
|---|---|---|---|
| 30 s | 6.9 | | 2 |
| 45 s | 13.9 | 3 | 3 |
| 60 s | 20.9 | 5 | 5 |
| from 106 s | 10.0 | 5 | 5 |

0 of 9,000 requests failed. The real rate at 30 s was 25 per pod; `rate(…[1m])` still averaged in
the time before the load, so the HPA lags behind by up to a minute.

**Three page HPAs on one Deployment.** Applied together (CPU, memory, multi-metric), all three got
`ScalingActive=False`, reason `AmbiguousSelector`. The CPU HPA, which had been scaling before, no
longer did anything.

**The page's multi-metric HPA alone.** nginx doesn't export `http_requests_per_second`, so one of
its three metrics is always missing:

- under 3,000 requests/s it scaled 2 → 4 on CPU, with the event
  `invalid metrics (1 invalid out of 3)`;
- after the load it **stayed at 4 replicas**: still 4 ten minutes after the load ended, with the
  scale-down window at 5 minutes. Condition: `ScalingActive=False FailedGetPodsMetric: unable to
  get metric http_requests_per_second: no metrics returned from custom metrics API`.

So that HPA scales up, never down: it only costs money.

**verify.sh**, both apps at once (3,000 requests/s to web-app, 50 to metrics-app, 2 minutes):

| | web-app (CPU 50%) | metrics-app (10 req/s per pod) |
|---|---|---|
| scaled above 2 after | 37 s | 37 s |
| peak replicas | 3 | 5 |
| failed requests | 0 of 359,312 | 0 of 6,001 |
| back at 2 replicas after the load | 318 s | 338 s |

19 of 19 checks passed, in 7 min 43 s. The run before it, with my 15 s scale-up periods, gave
nearly the same numbers (52 s and 32 s up, peaks 4 and 5, back after 319 s and 329 s): with a
single step of at most +4 pods, the period hardly matters at this load.

### What the tests found

I checked `verify.sh` by breaking the setup on purpose (`--static`, the checks without load):

| Mutation | Result |
|---|---|
| none | 13 passed |
| prometheus-adapter scaled to 0 | 4 failed: the custom metrics API, the metric listed, its values, the metrics-app HPA. The CPU HPA is unaffected |
| web-app's CPU **request** removed, limit kept | **13 passed**: Kubernetes sets the request to the limit (200m), the HPA keeps working |
| web-app without `resources` | 3 failed: requests, limits, and the HPA (`missing request for cpu in container web`) |

Two things I got wrong on the way:

- My first requests check read the Deployment. It reported a missing request although the pods had
  one (from the limit). It now reads the running pods, which is what the HPA uses.
- In the first adapter mutation, the CPU HPA failed too. That was the previous mutation's new pods,
  which had no metrics yet, not the adapter.

The CI runs `verify.sh`, then both mutations, and expects the static checks to fail.

**CI** ([run 49405145576](https://github.com/floehden/advent-of-devops/actions/runs/49405145576)):
passed on the first run, in 12 min 30 s for the cluster job, including a fresh `setup.sh`. On the
GitHub runner: scale-up after 27 s (web-app) and 42 s (metrics-app), 0 of 359,902 and 0 of 6,000
requests failed, back at 2 replicas after 316 s and 327 s. Both mutations failed the static checks
with the same counts as locally (3 and 4).


### Comparison with the reference solution

The page includes its solution: metrics-server install, the three HPAs, an Express app with custom
metrics, and a busybox load generator. I ran its files ([page/](page/)) on the same cluster.

| | Page | Mine |
|---|---|---|
| metrics-server | `latest`, patched with `kubectl patch` | v0.9.1 pinned, same flag as a kustomization |
| CPU HPA | works | identical spec |
| Custom metric reaches the HPA | **no**: no Prometheus, no adapter, no rule; the app isn't deployed | yes, and `verify.sh` checks it scales on it |
| Multi-metric HPA | on nginx, which has no such metric: scales up, **never down** | metrics on the app that exports them |
| CPU, memory and multi HPA on one Deployment | **all three disabled** (`AmbiguousSelector`) if applied together | one HPA per Deployment |
| Memory HPA | nginx at 5% of its request: never triggers | – |
| Load generator | busybox loop: 6–7% CPU, no scaling; ab: stops at the first refused connection | k6 at a fixed rate, failures counted |
| Readiness probe | none: 24 refused connections during one scale-up | yes: 0 |
| Checklist step 4 (requests set) | `grep -A 4 "resources:"` on the Deployment | the running pods' requests |

**Its metrics app** ([page/app-with-metrics.js](page/app-with-metrics.js)), run locally with the same
Express and prom-client versions:

- **Every URL path is a new time series.** It labels with `req.path`. 500 requests to random paths
  created 502 counter series and 7,028 histogram lines, and `/metrics` grew to 636 KB. Any scanner
  hitting the app can grow Prometheus without limit. Mine labels with the route pattern.
- **No series before the first request**, so the HPA shows `<unknown>` until there's traffic.
- **It counts its own scrapes** (`path="/metrics"`) as requests.
- **No `/health`** (404), so there's nothing for a readiness probe.

Its custom-metric target of 1,000 requests/s per pod would also need 2,000 requests/s just to
reach the target on 2 pods, so the test load could never show scaling on it.

### Learnings

- **An HPA is only as good as its metric pipeline.** "Scale on requests per second" is four
  components, and the page's solution has one of them. Check `kubectl describe hpa`: the conditions
  say exactly which link is missing.
- **A missing metric doesn't stop scale-up, it stops scale-down.** That's the expensive failure: it
  looks like it works under load.
- **One HPA per workload.** Two HPAs on the same pods don't add up, they switch each other off.
- **Utilization is relative to the request.** Without a request it fails; with only a limit, it
  silently uses the limit.
- **Test scaling with a fixed request rate.** A loop that waits for each answer sends less load the
  slower the app gets, which hides exactly the case you want to test.
- **Scaling is a deployment of new pods.** Without a readiness probe, every scale-up sends a few
  requests to pods that aren't listening yet.
- **Test that the checks can fail, and look at the ones that don't.** The CPU-request mutation
  passed, and the reason was a Kubernetes default I didn't know, not a weak check.

---

## Resources

- [Kubernetes: Horizontal Pod Autoscaling](https://kubernetes.io/docs/concepts/workloads/autoscaling/horizontal-pod-autoscale/) (algorithm, tolerance, behavior, multiple metrics)
- [Kubernetes: HPA walkthrough](https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale-walkthrough/)
- [metrics-server](https://github.com/kubernetes-sigs/metrics-server)
- [prometheus-adapter: configuration walkthrough](https://github.com/kubernetes-sigs/prometheus-adapter/blob/master/docs/config-walkthrough.md)
- [Prometheus: metric and label naming](https://prometheus.io/docs/practices/naming/) (cardinality)
- [k6: constant-arrival-rate](https://grafana.com/docs/k6/latest/using-k6/scenarios/executors/constant-arrival-rate/)
- [Kubernetes: resource requests defaulting to limits](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/#requests-and-limits)
