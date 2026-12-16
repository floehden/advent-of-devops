# Day 19 – Load Testing

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-19>
> **Difficulty:** Intermediate · **Topic:** Performance

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Find out how much traffic the page's Express app handles, where it breaks, and why, then fix the
bottleneck and show with the same tests that the fix works.

```
k6 (grafana/k6:2.4.0) ──► baseline  the page's app.js, unchanged       2 CPUs, 256 MB
   fixed request rates ──► improved  same API, /cpu on 2 worker threads  2 CPUs, 256 MB
        │
        └─► results/: k6 output, summary JSON, HTML report, CPU/memory samples, REPORT.md
```

The headline: on the page's app, **overloading `/cpu` made `/health` take 19 seconds**. A load
balancer would have taken the instance out of service because one endpoint was busy. With the
`/cpu` work on worker threads, `/health` stayed under 1 ms at the same load, and the capacity on
`/cpu` doubled on the same 2 CPUs.

## Today's Challenge

### Description

Before launching, you need to verify your application can handle production traffic. Load testing
reveals performance bottlenecks and capacity limits.

### Task

Perform load testing on a web application.

### Requirements

- Set up load testing tools
- Create realistic test scenarios
- Measure response times and throughput
- Identify performance bottlenecks
- Generate performance reports

### Targets

- [x] Load test successfully executed
- [x] Performance metrics collected
- [x] Bottlenecks identified
- [x] Response time P95 < 500ms: per endpoint, see [why](#one-p95-over-everything-means-nothing)
- [x] Error rate < 1%: 0 % in every run within capacity

### Sample app (from the page)

[page/app.js](page/app.js): Express with `/fast` (JSON at once), `/slow` (waits 500 ms), `/cpu`
(`Math.sqrt` in a loop, 1,000,000 times), `/variable` (waits 0–1000 ms) and `/health`.

### Solution and validation (from the page)

k6 scripts for a load test ([page/basic-load-test.js](page/basic-load-test.js): 10 → 50 → 100 VUs
over 5 minutes, `/fast`, `/slow` and `/variable` with 1 s sleeps, `p(95)<500`), a spike test
([page/spike-test.js](page/spike-test.js): 500 VUs on `/fast`) and a stress test
([page/stress-test.js](page/stress-test.js): up to 400 VUs on `/cpu`); Apache Bench
([page/run-ab-tests.sh](page/run-ab-tests.sh)); wrk with a Lua report
([page/wrk-test.lua](page/wrk-test.lua)); and [page/load-test.sh](page/load-test.sh) running all
three. Its checklist: `k6 run basic-load-test.js` exits 0, and `k6 run … | grep` for
`http_req_failed`, `p(95)` and `timeout`; three runs should be similar.

## Key concepts

### Open and closed models

A **closed model** has a fixed number of virtual users, each sending a request and waiting for the
answer before the next one. When the app gets slower, the users send less: the test eases off
exactly when it should press. A **closed** test can't tell you "the app handles 800 requests per
second", only "100 users that wait for each other got this much".

An **open model** sends a fixed number of requests per second, however long the answers take
(k6's `constant-arrival-rate`). That's how real traffic behaves: visitors don't wait for each
other. All my scripts use it; the page's use VUs.

In an open model, VUs are only the means: k6 needs `rate × response time` of them in flight. The
page's formula for that (`VUs = RPS × response time`) is right, it just isn't used in its scripts.
When k6 runs out of VUs, it **drops** the request and counts it in `dropped_iterations`. Beyond
capacity, that's where overload shows.

### One p95 over everything means nothing

The page's load test checks one `p(95)<500` across `/fast`, `/slow` and `/variable`. A third of
those requests wait 500 ms by design, and half of `/variable` waits longer, so at least half of
all requests take more than 500 ms and the threshold can't pass. Measured: **p95 856 ms, the test
fails on its own app**. My thresholds are per endpoint: what the endpoint costs by design plus
100 ms (`/slow` < 600 ms, `/variable` < 1100 ms, `/fast` and `/cpu` < 100 ms).

### Why `/cpu` hurts everything

Node runs JavaScript on one thread. While the `/cpu` loop runs (about 1.1 ms here), nothing else
happens: no other request is read or answered, not even `/health`. As long as `/cpu` requests come
in slower than one thread finishes them, nobody notices. Beyond that, they queue, and every other
request queues behind them.

The fix is to move the calculation to **worker threads** ([app/pool.js](app/pool.js): two workers
and a queue). The main thread only receives the request, hands it over and answers when the result
is back, so it stays free for `/fast` and `/health`. On 2 CPUs, the two workers also use both.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Load model | VUs (closed) | fixed request rates (open) | the load doesn't drop when the app slows down |
| p95 threshold | one, over all endpoints | per endpoint: design cost + 100 ms | the page's can't pass by design |
| Stress test | 100 → 400 VUs, no thresholds | fixed rates in steps, thresholds per step | gives a capacity number |
| Spike test | `/fast`, no thresholds | `/fast`, thresholds for the spike and for the time after it | checks the recovery |
| Bottleneck | named as a goal, no test | `/cpu` overload with `/fast` and `/health` probed | shows what the bottleneck does to the rest |
| App | `app.js` | the same as `baseline`, plus `improved` with worker threads | test the fix with the same tests |
| Environment | the local machine | both apps in containers with 2 CPUs and 256 MB, k6 in the same network | the same limits on a laptop and in CI |
| Report | `--out html=report.html` (doesn't exist in k6) | k6's web dashboard export per run, summary JSON, CPU/memory samples, `REPORT.md` | |
| ab, wrk | part of the solution | run once for the comparison | k6 covers what they do; see what wrk's script gets wrong |

## Tools

| Tool | Version | For |
|---|---|---|
| k6 | 2.4.0 (`grafana/k6` image) | all tests |
| Node.js, Express | 24, 5.3.0 | both apps |
| Docker Compose | OrbStack, Docker 29.8 | apps and k6 with CPU limits |
| Apache Bench, wrk | Alpine packages | the page's scripts, for the comparison |
| jq, shellcheck | 1.8, 0.12 | report, scripts |

## How to verify

```bash
cd day-19
(cd app && npm install && npm test)   # 4 worker pool tests

./verify.sh                           # 8 checks, ~7.5 minutes; leaves results/ and results/REPORT.md

# single runs (full length)
./run.sh load improved                # 2 minutes, 190 req/s mixed
./run.sh stress baseline              # /cpu from 200 to 2000 req/s, 20 s steps
./run.sh bottleneck baseline -e CPU_RATE=1200
./run.sh page-basic baseline          # the page's script, unchanged (5 minutes)
./report.sh                           # results/REPORT.md from every run in results/
open results/load-improved.html       # charts

docker compose down
```

---

## My solution

### Files

| File | What |
|---|---|
| [app/server.js](app/server.js) | the page's API, `/cpu` through the pool; `/health` shows the pool; graceful shutdown |
| [app/pool.js](app/pool.js), [app/cpu-worker.js](app/cpu-worker.js) | a fixed pool of worker threads with a queue |
| [app/test/pool.test.js](app/test/pool.test.js) | same result as the inline loop, more tasks than workers, the event loop stays free, a crashing worker |
| [app/Dockerfile](app/Dockerfile) | one image with both apps (`baseline.js` is the page's `app.js`), non-root |
| [compose.yml](compose.yml) | `baseline` and `improved` with 2 CPUs and 256 MB each; k6 |
| [k6/load.js](k6/load.js) | expected traffic: `/fast` 100, `/cpu` 50, `/slow` 20, `/variable` 20 req/s |
| [k6/stress.js](k6/stress.js) | `/cpu` in fixed-rate steps; capacity = highest step that passes |
| [k6/spike.js](k6/spike.js) | `/fast` 50 → 1000 → 50 req/s, the spike and the recovery |
| [k6/bottleneck.js](k6/bottleneck.js) | `/cpu` overloaded, `/fast` and `/health` probed |
| [run.sh](run.sh) | one test against one app; output, JSON, HTML, CPU/memory samples; k6's exit code |
| [report.sh](report.sh) | `results/REPORT.md`: every threshold with its value, the capacity, peak CPU and memory |
| [verify.sh](verify.sh) | shortened versions of everything, compared between the two apps |
| [page/](page/) | the page's files, unchanged |

### Design decisions

- **Two apps, same container limits.** The improvement is only an improvement if it's measured
  the same way. Both get 2 CPUs and 256 MB; the numbers in CI come from the same limits.
- **Compare, don't hard-code.** A GitHub runner isn't my laptop. `verify.sh` doesn't expect
  "800 req/s"; it expects the improved app to hold more than the page's app, and it overloads
  `/cpu` at 1.5 times the page's app's capacity *measured in the same run*. On my machine the
  ratio is 2; on a 4-CPU GitHub runner it was 1.25 to 1.5, because k6 takes a core there and the
  two worker threads don't get two full ones. Without the pool it's 1.0. The bottleneck check is
  the one with a wide margin: seconds against milliseconds.
- **Thresholds from what the endpoint does**, not one number for everything.
- **The pool size is configured** (`WORKERS=2`): `os.availableParallelism()` reports the host's
  CPUs, not the container's limit.
- **Stress capacity from dropped requests too.** k6 caps the requests in flight (400 VUs), so
  beyond capacity the p95 of the requests that do go out stays around 200 ms. The overload shows
  as dropped requests, so each step's thresholds include them (at most 0.1 %).
- **k6's exit code is the result.** `run.sh` passes it through; nothing is piped through `grep`
  that would hide it.

### Results

On a MacBook (arm64, 10 CPUs; both apps limited to 2 CPUs; a kind cluster for another project
was running at the same time), full-length runs:

| Test | Page's app | Improved |
|---|---|---|
| Load, 2 min, 190 req/s | ✅ `/fast` p95 4.4 ms, `/cpu` 5.9 ms, `/slow` 508 ms, `/variable` 952 ms; 0 % failed; peak 36 % CPU | ✅ 2.6 / 6.5 / 506 / 947 ms; 0 % failed; peak 40 % CPU |
| Stress, `/cpu`, 20 s steps | **800 req/s**; at 1000: requests dropped; peak 148 % CPU | **1600 req/s**; at 2000: requests dropped; peak 268 % CPU¹ |
| Bottleneck, `/cpu` at 1200 req/s, 30 s | ❌ `/fast` p95 **25.5 s**, `/health` p95 **19.2 s** | ✅ `/fast` p95 0.58 ms, `/health` 0.79 ms |
| Spike, `/fast` 50 → 1000 req/s | ✅ p95 2.9 ms during, 3.4 ms after | ✅ 2.7 ms during, 3.1 ms after |
| Memory peak | 25–34 MiB | 40–54 MiB (two worker threads) |

¹ `docker stats` briefly shows more than the 200 % limit; the CPU quota is enforced over time
windows.

- **At normal traffic, the page's app is fine.** The load test passes on both: 50 req/s of `/cpu`
  keep one thread busy 5 % of the time. The bottleneck only matters near capacity, which is why a
  load test at the expected traffic alone wouldn't have found it.
- **A spike on `/fast` doesn't find anything either.** 1000 req/s of `/fast` are cheap for both;
  the page's spike test targets the one endpoint that can't show the problem.
- **[verify.sh](verify.sh):** 8 of 8 in 450 s, with shortened runs: capacity 800 vs 1600 req/s
  again; bottleneck at 1200 req/s: `/fast` p95 16.5 s and `/health` 12.0 s on the page's app,
  0.4 ms and 0.3 ms on the improved one.
- **Unit tests:** 4 of 4.
- **CI** ([run 49910959962](https://github.com/floehden/advent-of-devops/actions/runs/49910959962),
  4-CPU GitHub runner): verify.sh 8 of 8. Capacity 400 vs 500 req/s; bottleneck at 600 req/s:
  `/fast` p95 14.7 s and `/health` 2.9 s on the page's app, 0.7 ms and 0.9 ms on the improved one;
  the page's test fails its threshold with p95 850 ms. The mutation run: 6 passed, 2 failed
  (capacity 400 vs 400; `/fast` 12.4 s under overload).

### What the tests found

**The mutation.** `IMPROVED_ENTRY=baseline.js ./verify.sh` runs the page's app as the "improved"
one, as if the worker pool were removed: **2 failed** (capacity 800 vs 800 req/s; `/fast` p95
16.5 s under `/cpu` overload). Everything else still passes, which shows what each check covers:
only stress and bottleneck see this bottleneck. CI runs the mutation too.

**My own mistake.** The first load run failed on both apps with 17 and 18 dropped requests, while
every latency was fine. The scripts started with 5 VUs per scenario; `/slow` and `/variable` need
up to `20 req/s × 1 s` in flight, so k6 dropped requests while it started more VUs. That was the
load generator, not the app. Now each scenario starts with `rate × slowest response × 1.5` VUs, the
page's own formula. Same lesson as on [Day 16](../day-16/README.md#learnings): check the load
generator before blaming the app.

**The first CI run: permission denied.** On the runner every number in verify.sh's output was
empty. k6 had run and its thresholds had passed, but it couldn't write its JSON or HTML:
`open /results/load-improved.json: permission denied`. The k6 image runs as its own user
(uid 12345), and on Linux the bind-mounted `results/` belongs to the runner's user. Docker Desktop
on macOS doesn't enforce that, so it worked locally. `run.sh` now runs k6 as the host user
(`--user "$(id -u):$(id -g)"`). The same run showed that the stress steps were too coarse for a
runner (400 → 600 req/s); they're now 100 req/s apart up to 800, and the check asks for more
capacity instead of a fixed factor: the second run measured 400 vs 500 req/s, exactly on a 1.25×
line.

**The stress threshold was too strict at first.** "No dropped requests" failed the 400 req/s step
on the page's app because of a single dropped request out of 8,000. Now at most 0.1 % per step.

### Comparison with the reference solution

All run against the page's app in the same container (2 CPUs).

| | Page | Mine |
|---|---|---|
| `basic-load-test.js` | **fails its own threshold**: p95 856 ms > 500 ms (exit 99), by design of the endpoints it mixes | thresholds per endpoint; pass |
| Its sample output | 25,000 requests at 417/s, p95 95 ms, iterations 3.04 s | measured: 10,878 requests at 36/s, p95 856 ms, iterations 4.02 s. At most 100 VUs with 3 s of sleep per iteration can't make 139 iterations/s |
| Custom `errors` rate | `errorRate.add(1)` only on failure: "0 out of 0", the threshold passes because there's no data; with one failure the rate would jump to 100 % | k6's built-in `checks` and `http_req_failed` |
| Stress test | VUs, no thresholds: always exits 0, finds no limit | steps with thresholds: 800 vs 1600 req/s |
| Spike test | on `/fast`, no thresholds | the same endpoint, with thresholds for the spike and the recovery; plus a bottleneck test on the endpoint that matters |
| Bottleneck | a target, not tested | `/health` 19 s on the page's app under `/cpu` overload; fixed with worker threads |
| wrk script | prints `Errors: 0 (nan%)`; measured against a server answering **500 to all 349,807 requests**: still `Errors: 0 (nan%)`. Its counters live in each wrk thread, `done()` sees none of them | – |
| ab | works: `/fast` 15,102 req/s, 0 failed; `/slow` with 10 connections: 19.5 req/s, which is just 10 ÷ 0.5 s | – |
| HTML report | `k6 run --out html=report.html`: `invalid output type 'html'` | `--out web-dashboard=export=…html` |
| Checklist 2–4 | `k6 run … \| grep`: the pipe hides k6's exit code, and each check reruns the 5-minute test | one run, k6's exit code, a report |
| Checklist 5 | three runs "should be similar", nothing compares them | the two apps compared in the same run |

What the page gets right: the test types (load, stress, spike, soak) and the VU formula, and
"test in staging, ramp up, monitor, run more than once". A soak test isn't here either.

### Learnings

- **A load test at expected traffic won't find a capacity problem.** Both apps passed. The
  bottleneck showed up only when one endpoint was pushed past its limit, and then everything broke.
- **Overload on one endpoint is everyone's problem** when they share an event loop. The health
  check is the dangerous one: a slow `/health` makes the load balancer remove healthy instances.
- **Use an open model.** A fixed request rate keeps pressing when the app slows down; VUs that wait
  for each answer ease off and hide the limit.
- **Thresholds per endpoint**, from what each one costs. A single p95 over different endpoints
  measures the mix, not the app.
- **Check the load generator.** k6's dropped requests were its own missing VUs, not the app.
- **Test the report, too.** The page's wrk report says 0 errors for 100 % errors, and its
  custom error rate passes because it never gets data. A number that can't change isn't a
  measurement.
- **Compare instead of hard-coding**, so the same check works on a laptop and a CI runner.
- **Docker Desktop hides file ownership.** A container that writes to a bind mount as its own
  user works on a Mac and fails on Linux; run it as the host user.

---

## Resources

- [k6: open and closed models](https://grafana.com/docs/k6/latest/using-k6/scenarios/concepts/open-vs-closed/)
- [k6: constant-arrival-rate](https://grafana.com/docs/k6/latest/using-k6/scenarios/executors/constant-arrival-rate/), [dropped iterations](https://grafana.com/docs/k6/latest/using-k6/scenarios/concepts/dropped-iterations/)
- [k6: thresholds on tags](https://grafana.com/docs/k6/latest/using-k6/thresholds/)
- [k6: web dashboard and HTML report](https://grafana.com/docs/k6/latest/results-output/web-dashboard/)
- [k6: test types](https://grafana.com/docs/k6/latest/testing-guides/test-types/)
- [Node.js: don't block the event loop](https://nodejs.org/en/learn/asynchronous-work/dont-block-the-event-loop)
- [Node.js: worker threads](https://nodejs.org/api/worker_threads.html)
- [wrk: scripting (per-thread Lua states)](https://github.com/wg/wrk/blob/master/SCRIPTING)
