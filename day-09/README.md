# Day 09 – Fix a Failing Pod

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-9>
> **Difficulty:** Intermediate · **Topic:** Kubernetes

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Day 5 was debugging a broken container with Docker. Day 9 is the same skill one level up:
a pod that doesn't come up in Kubernetes. The difference is how many places a problem can hide.
Kubernetes has to schedule the pod, pull the image, start the container, pass the probes, and
connect the Service, and each step has its own failure, its own status and its own place to look.

The goal is the same as on Day 5: find **every** root cause with a method, not by guessing,
**document** the trail, and leave tools behind that make the next debugging session shorter.

## Today's Challenge

### Scenario

Your pod is stuck in `CrashLoopBackOff`. The application worked fine locally with Docker, but
something is wrong in the Kubernetes deployment.

### Task

Debug and fix a failing Kubernetes pod.

### Requirements

- [x] Identify the root cause of the pod failure
- [x] Use kubectl debugging commands effectively
- [x] Fix the underlying issue
- [x] Verify the pod runs successfully
- [x] Document the troubleshooting process

### Targets

- [x] Pod status changes from `CrashLoopBackOff` to `Running`
- [x] All containers in the pod are ready
- [x] Application responds to requests
- [x] Root cause identified and documented

### Sample app

[`broken-deployment.yaml`](broken-deployment.yaml), unchanged from the page: a Namespace, a
ConfigMap (`DATABASE_URL`, empty `API_KEY`), a Deployment running `nginx:wrongtag` with a liveness
probe on port 8080, requests of 8 CPUs and 10 Gi, and a Service on port 80 → 3000. Its comments
point at four problems: the empty API key, the image tag, the probe port and the resources.

### Validation (from the page)

A 7-point checklist: pods `Running`, no restarts, all containers ready, no warning events, normal
startup logs, probes passing, and the app answering through the Service (with a `curlimages/curl`
pod). Plus `kubectl top pod` for "reasonable" usage, and "Advanced debugging" with ephemeral
containers, node debugging and a netshoot pod.

### Best practices (from the page)

| Do | Don't |
|---|---|
| Check logs first | Skip previous logs (`--previous`) |
| Use `describe`: events and state | Ignore events |
| Check resource usage (OOMKilled is common) | Guess |
| Validate probes (wrong port is frequent) | Forget namespaces |
| Test locally first | Use `:latest` |
| Set proper timeouts | |

## Key concepts

### A pod fails in stages, and each stage hides the next

```text
 scheduled? ──▶ image pulled? ──▶ container created? ──▶ started? ──▶ probes pass? ──▶ Service reaches it?
     │               │                  │                   │              │                   │
  Pending       ErrImagePull     CreateContainer-       CrashLoop-     restarts /         "works" in
  FailedSchedu- ImagePullBack-   ConfigError            BackOff        not Ready          kubectl get pods,
  ling          Off              (missing key, ...)     (exit code)                       fails for users
```

Kubernetes stops at the first stage that fails, so the broken deployment only ever shows **one**
problem at a time. A pod that can't be scheduled never pulls an image; an image that can't be pulled
never gets probed. Fixing one problem reveals the next. That's why "fix it and look again" is the
method, and why the status the page promises (`CrashLoopBackOff`) is not the first one you see.

### Where to look, by stage

| Stage | Status | Where the reason is |
|---|---|---|
| Scheduling | `Pending`, no node | `kubectl describe pod` → event `FailedScheduling` ("Insufficient cpu"). No logs: nothing ran |
| Image | `ErrImagePull` → `ImagePullBackOff` | events: "failed to resolve reference … not found". `kubectl logs` only says "image can't be pulled" |
| Container config | `CreateContainerConfigError` | `describe`: e.g. "couldn't find key X in ConfigMap" |
| Running | `CrashLoopBackOff`, `RESTARTS` going up | `kubectl logs --previous`, last state's **exit code** and **reason**, events `Unhealthy` / `Killing` |
| Traffic | pod `Running`, requests fail | `kubectl get endpointslices`, compare `targetPort` with what the process listens on |

### `CrashLoopBackOff` doesn't mean it crashed

It means "this container keeps stopping, and the kubelet waits longer before each restart"
(10 s, 20 s, 40 s, … up to 5 minutes). The *reason* it stops is in the last state: a real crash
has a non-zero exit code; here the exit code was **0**, because the kubelet stopped a healthy nginx
after failed liveness probes. Between restarts the pod shows `Running`, so a single
`kubectl get pods` can miss it entirely.

### Ephemeral debug containers

`kubectl debug <pod> --image=busybox --target=app` adds a temporary container to a running pod.
It shares the pod's network and (with `--target`) the app container's processes. That's how to
inspect an image that has no shell or tools, without changing the Deployment: here it answered
"which port does nginx actually listen on?" with `netstat`.

## Where our setup differs from the page

| Topic | Page | Here | Why |
|---|---|---|---|
| Cluster | any (output shows 3 nodes) | kind, one node, Kubernetes 1.37 | the failures depend on node size, see "Debugging log" |
| `kubectl top` | assumed to work | metrics-server v0.9.1 installed with `--kubelet-insecure-tls` | kind has no metrics-server; its kubelets use self-signed certificates |
| Test pod | `curlimages/curl` (`:latest`) | `curlimages/curl:8.17.0` | the page's own "don't use :latest" |
| Fixed manifest | ConfigMap with values for `DATABASE_URL`, `API_KEY`, `LOG_LEVEL` | no ConfigMap | nginx reads none of them, see "Not root causes" |

## Tools

kubectl 1.37.3, kind (node image `kindest/node:v1.37.0`, pinned), kubeconform 0.8.0, Trivy 0.77.0,
shellcheck 0.12.0, jq, metrics-server v0.9.1 (in the cluster). All from Day 8, nothing new to
install.

## How to verify

From `day-09/`:

```bash
kind create cluster --config kind-config.yaml
kubectl wait --for=condition=Ready nodes --all --timeout=120s

# Optional, for kubectl top
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.9.1/components.yaml
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'

# Reproduce and triage
kubectl apply -f broken-deployment.yaml
./diagnose.sh                      # pods, warning events, per-container reasons, Service ports

# Fix and verify (the page's 7-point checklist)
kubectl delete -f broken-deployment.yaml
kubectl apply -f fixed-deployment.yaml
./verify.sh

# Static checks (also in CI)
kubeconform -strict -summary -kubernetes-version 1.37.0 broken-deployment.yaml fixed-deployment.yaml
trivy config --severity HIGH,CRITICAL --exit-code 1 --skip-files broken-deployment.yaml .
shellcheck diagnose.sh verify.sh

kind delete cluster --name advent-day09
```

Both scripts use the context `kind-advent-day09` unless `KUBE_CONTEXT` says otherwise.

## My solution

### Files

```text
day-09/
├── broken-deployment.yaml   # from the page, unchanged
├── fixed-deployment.yaml    # every root cause fixed, names as on the page (fixed-app)
├── diagnose.sh              # read-only triage for any namespace
├── verify.sh                # the page's 7-point checklist, automated
├── kind-config.yaml         # single-node cluster, node image pinned
└── .trivyignore             # one accepted finding, with the reason
```

CI: [`.github/workflows/day-09-debug-pod.yml`](../.github/workflows/day-09-debug-pod.yml). It runs a
`lint` job (kubeconform on both manifests, Trivy on the fixed one, shellcheck) and a job that
applies the broken deployment, asserts it never becomes available, runs `diagnose.sh`, then applies
the fix and runs `verify.sh`.

### Debugging log

One problem at a time, as Kubernetes reveals them. Each fix was applied to the running Deployment
(`kubectl set image`, `kubectl patch`) to see what fails next; the result is
`fixed-deployment.yaml`.

**1. `ErrImagePull`: the image doesn't exist.**

```text
$ kubectl get pods -n broken-app
NAME                          READY   STATUS         RESTARTS   AGE
broken-app-785d5ffc84-cfz8x   0/1     ErrImagePull   0          40s

$ kubectl describe pod ... (events)
Warning  Failed   kubelet  Failed to pull image "nginx:wrongtag": ... docker.io/library/nginx:wrongtag: not found
Normal   BackOff  kubelet  Back-off pulling image "nginx:wrongtag"

$ kubectl logs deploy/broken-app -n broken-app
Error from server (BadRequest): container "app" ... is waiting to start: image can't be pulled
```

The page's best practice "check logs first" doesn't help here: nothing has run, so there are no
logs. The events have the reason. Also note the pod's **phase** is `Pending` even though it's
scheduled: phase `Pending` means "not all containers started", not "not scheduled".

Fix: `nginx:1.30.8-alpine`, a real and fixed version.

**2. `Pending`: 8 CPUs don't fit, but only during the rollout.**

```text
$ kubectl get pods -n broken-app
NAME                          READY   STATUS             RESTARTS   AGE
broken-app-54f5ff9f8f-dtx2r   0/1     Pending            0          75s     <- new pod, fixed image
broken-app-785d5ffc84-cfz8x   0/1     ImagePullBackOff   0          2m19s   <- old pod, still there

$ kubectl describe pod broken-app-54f5ff9f8f-dtx2r (events)
Warning  FailedScheduling  default-scheduler  0/1 nodes are available: 1 Insufficient cpu.
         preemption: 0/1 nodes are available: 1 No preemption victims found for incoming pod.
```

My kind node has 10 CPUs and 23.5 GiB allocatable (kind nodes see the whole Docker VM), so the
first pod with 8 CPUs and 10 Gi **was** scheduled. The image fix started a rolling update, and the
new pod needed another 8 CPUs while the old one (stuck in `ImagePullBackOff`, but scheduled) still
held its reservation: 16 of 10 CPUs. `kubectl describe node` showed `cpu 8950m (89%)` requested.
A request reserves capacity whether the container runs or not.

On a node with fewer than 8 CPUs, this is the **first** problem, and the image error never shows
up (no node, no pull). CI confirms it on a GitHub runner with 4 CPUs, from `diagnose.sh`:

```text
== Pods
NAME                          READY   STATUS    RESTARTS   AGE   IP       NODE
broken-app-785d5ffc84-rmj7s   0/1     Pending   0          46s   <none>   <none>
== Pod broken-app-785d5ffc84-rmj7s (not ready)
  not scheduled: 0/1 nodes are available: 1 Insufficient cpu. preemption: 0/1 nodes are available:
                 1 Preemption is not helpful for scheduling.
  requests: app={"cpu":"8","memory":"10Gi"}
== Services and their endpoints
  broken-app: targetPort 3000, endpoints:
```

The same manifest, two clusters, two different first symptoms.

Fix: requests 10m CPU / 16 Mi, limits 100m / 64 Mi, sized from measurements (see "Verification").

**3. `CrashLoopBackOff`: the liveness probe asks the wrong port.**

```text
time      READY  STATUS            RESTARTS
23:55:58  1/1    Running           2 (26s ago)
23:56:08  1/1    Running           3 (7s ago)
23:56:39  1/1    Running           4 (7s ago)
23:57:09  0/1    CrashLoopBackOff  4 (7s ago)

$ kubectl describe pod (state and events)
Last State:     Terminated
  Reason:       Completed
  Exit Code:    0
Liveness:  http-get http://:8080/health delay=5s timeout=1s period=10s #success=1 #failure=3
Warning  Unhealthy  Liveness probe failed: Get "http://10.244.0.8:8080/health": dial tcp 10.244.0.8:8080: connect: connection refused
Normal   Killing    Container app failed liveness probe, will be restarted
Warning  BackOff    Back-off restarting failed container app

$ kubectl logs <pod> --previous
[notice] 1#1: signal 3 (SIGQUIT) received, shutting down
[notice] 35#35: gracefully shutting down
...
[notice] 1#1: exit
```

The previous container's logs are the proof that nothing crashed: nginx received its stop signal
(the image's `STOPSIGNAL` is `SIGQUIT`) and shut down cleanly, exit code 0. The kubelet killed a
healthy process every 30 s (3 failed probes × 10 s). And between restarts the pod was `1/1 Ready`,
because there's no readiness probe: the Service would have sent traffic to it.

Which port is right? The manifest says 3000 (container port) and 8080 (probe). The image decides.
An ephemeral debug container, without touching the Deployment:

```text
$ kubectl debug <pod> -n broken-app --image=busybox:1.37 --target=app -- netstat -tlnp
Proto Recv-Q Send-Q Local Address  Foreign Address  State   PID/Program name
tcp        0      0 0.0.0.0:80     0.0.0.0:*        LISTEN  1/nginx: master pro
tcp        0      0 :::80          :::*             LISTEN  1/nginx: master pro
```

Port 80. With the probe on port 80 but the page's path, it still fails:
`Liveness probe failed: HTTP probe failed with statuscode: 404`. nginx has no `/health`
(`wget localhost/health` → `404 Not Found`, `wget localhost/` → `200 OK`).

Fix: probes on `/`, port `http` (the named container port, now 80), and a readiness probe.

**4. The Service points at a port nothing listens on.**

```text
$ kubectl get endpointslices -n broken-app
NAME               ADDRESSTYPE   PORTS   ENDPOINTS    AGE
broken-app-t7rfw   IPv4          3000    10.244.0.8   7m2s

$ kubectl run test --rm -i --image=curlimages/curl -- curl -sS -m 5 http://broken-app.broken-app.svc.cluster.local
curl: (7) Failed to connect to broken-app.broken-app.svc.cluster.local port 80 after 5 ms: Could not connect to server
```

The Service has an endpoint, the pod is `Running` and `Ready`, and still every request fails:
`targetPort: 3000`, nginx listens on 80. This one never shows up in `kubectl get pods`. The page's
comments don't mention it, and with the probe fixed alone the deployment would look healthy.

Fix: `containerPort: 80` named `http`, Service `targetPort: http`.

### Root causes

| # | Root cause | Symptom | Visible in |
|---|---|---|---|
| 1 | image tag `nginx:wrongtag` doesn't exist | `ErrImagePull` / `ImagePullBackOff` | events |
| 2 | requests of 8 CPUs / 10 Gi for nginx | `Pending`, `FailedScheduling: Insufficient cpu` (here: only during the rollout) | events, `describe node` |
| 3 | liveness probe on port 8080 and path `/health`; nginx serves port 80, and `/health` is a 404 | restarts every 30 s → `CrashLoopBackOff`, exit code 0 | events, `logs --previous`, last state |
| 4 | container port and Service `targetPort` 3000; nginx listens on 80 | pod healthy, requests fail | only by sending a request |

### Not root causes

- **`API_KEY: ""`** ("Empty! Will cause issues"). An empty value is still a value: the container
  started with `API_KEY=` in its environment (`kubectl exec … env`). nginx doesn't read it anyway.
  A **missing** key would have been a problem: a test pod referencing a key that doesn't exist got
  `CreateContainerConfigError: couldn't find key NOT_THERE in ConfigMap broken-app/app-config`.
- **`DATABASE_URL`** points at a `db` host that doesn't exist, but nothing connects to it.

### Fix

[`fixed-deployment.yaml`](fixed-deployment.yaml):

| Change | Why |
|---|---|
| `image: nginx:1.30.8-alpine` | root cause 1; a fixed version, not a floating tag |
| requests 10m / 16 Mi, limits 100m / 64 Mi | root cause 2; measured usage is 1m CPU / 2 Mi (`kubectl top`) |
| `containerPort: 80` named `http`; Service `targetPort: http` | root cause 4; the port name ties Service and probes to one number |
| liveness and readiness on `/`, port `http` | root cause 3, plus a readiness probe so traffic only reaches pods that answer |
| readiness `initialDelaySeconds: 2` | nginx's entrypoint needs about 0.5 s before it listens; probing at once logged one "connection refused" per pod, and the retry came 5 s later |
| `NGINX_ENTRYPOINT_WORKER_PROCESSES_AUTOTUNE=1` | nginx starts one worker per **node** CPU (10 here) regardless of the 100m limit; the image's entrypoint can size them from the CPU limit: 1 worker, 3.4–7.3 MiB instead of 12.5 MiB |
| no ConfigMap, no env vars | nginx reads none of them; an API key would belong in a Secret |
| 2 replicas, names `fixed-app` | as on the page, so its commands work unchanged |
| namespace enforces Pod Security `baseline`, warns for `restricted`; seccomp `RuntimeDefault`, `allowPrivilegeEscalation: false`, no service account token | hardening that works with the official nginx image, which starts as root |

### Verification

`./verify.sh` (the page's checklist):

```text
1. Pod is running
  PASS phases: 2 Running
2. No restarts
  PASS restarts in total: 0
3. All containers ready
  PASS 2 of 2 containers ready
4. No warning events for the fixed pods
  PASS warning events: 0
5. Logs show a normal startup
  PASS fixed-app-...: nginx started its worker process(es)
  PASS fixed-app-...: no [error] or [emerg] lines
6. Probes configured and passing
  PASS readiness and liveness probe the container port "http"
  PASS failed probes: 0
7. Application responds through the Service
  PASS in-cluster request: <title>Welcome to nginx!</title>
```

Passed three times in a row, each time from a freshly created namespace. The page's own commands
work too: `kubectl port-forward svc/fixed-app 8080:80` serves the welcome page, and

```text
$ kubectl top pod -n broken-app
NAME                         CPU(cores)   MEMORY(bytes)
fixed-app-6f49b69979-jq6dg   1m           2Mi
fixed-app-6f49b69979-jxm5v   1m           2Mi
```

That's 1/8000 of the CPU and 1/5000 of the memory the broken deployment requested.

`./diagnose.sh` against the broken deployment (shortened):

```text
== Warning events, oldest first
... broken-app-785d5ffc84-sxggh   Failed   Failed to pull image "nginx:wrongtag": ... not found
== Pod broken-app-785d5ffc84-sxggh (not ready)
  container app: restarts 0
    now:  waiting ImagePullBackOff Back-off pulling image "nginx:wrongtag": ...
== Services and their endpoints
  broken-app: targetPort 3000, endpoints: 10.244.0.29(false)
  container ports: broken-app-785d5ffc84-sxggh=3000
```

### What the tools found

- **kubeconform:** both manifests are valid (7 resources). The bugs are all in values a schema
  can't judge: a tag, a port number, a resource amount.
- **Trivy:** the broken manifest has 3 HIGH findings (no security context, root allowed). The fixed
  one has one HIGH left, `KSV-0014` (*readOnlyRootFilesystem*), accepted in
  [`.trivyignore`](.trivyignore). I tested it: with a read-only root filesystem the image's
  entrypoint can't edit `/etc/nginx`, so the worker autotune fails (10 workers again) and the IPv6
  listener isn't added (`wget localhost` → `::1` → connection refused). Doing it properly means
  shipping our own `nginx.conf`, which is a hardening task for another day. Trivy's inline
  `#trivy:ignore` comments don't work for Kubernetes YAML in 0.77 (tested above the container,
  the document and the `securityContext`); `.trivyignore` does.
- **The first version of `verify.sh` failed its own check 4**: every new pod logged one
  `Readiness probe failed: … connection refused`. That led to the measured 0.5 s entrypoint time
  and the 2 s readiness delay. A 1 s delay wasn't enough: on a fresh namespace both pods failed
  their first probe again, probably because the start of the container and nginx's 0.5 s of
  entrypoint scripts together left too little margin.

- **Check 5 of `verify.sh` only worked on fresh pods.** It read the last 50 log lines, but nginx
  writes an access log line for every probe request: after 10 minutes, 115 of 135 lines came from
  `kube-probe`, and the startup message was gone from the tail. It reads the whole log now. Found by
  running the script against older pods, not in CI, where the pods are always seconds old.
- **shellcheck in CI disagreed with shellcheck locally.** The runner's 0.11.0 reported SC2016 for a
  `bash -c '…'` construct that 0.12.0 accepts. The construct was clumsy anyway and is a function now.
  Later, 0.9.0 couldn't parse a nested `${title:-${body:0:200}}` after a heredoc (0.11.0 and 0.12.0
  could), so it's a separate assignment. CI prints its shellcheck version; the scripts pass with
  0.9.0, 0.11.0 and 0.12.0.
- **Check 7 was flaky in CI.** It used the page's `kubectl run --rm -i … curl`: one run passed, the
  next got no response body. For a command that finishes in milliseconds, `kubectl run -i` can attach
  too late and miss the output. The check now starts the curl pod, waits until it has `Succeeded` or
  `Failed`, and reads its logs. With the Deployment scaled to 0 it fails after 8 s with
  `pod Failed, curl: (28) Connection timed out`, so the failure path is tested too. The curl pod
  also meets Pod Security `restricted` now, so the namespace no longer warns about it.

**CI** ([run 48185872467](https://github.com/floehden/advent-of-devops/actions/runs/48185872467)):
green after three pushes; `lint` 12 s, `reproduce-and-fix` 1 min 46 s. The broken deployment never
becomes available and is `Pending` (`Insufficient cpu`, see the debugging log), and the fixed one
passes all 7 checks.

### Prevention

- **Probe the port by name** (`port: http`), never by number, and point the Service's `targetPort`
  at the same name. Then there's only one number to get right.
- **Know the image's port and endpoints before writing probes.** `docker run` + `docker ps`, or
  `netstat` in a debug container. Probing a `/health` that doesn't exist is as broken as probing
  the wrong port.
- **Size requests from measurements.** `kubectl top` (or Prometheus later) instead of round numbers.
  Requests reserve capacity even for pods that never start.
- **Test by sending a request**, not by reading `kubectl get pods`. Root cause 4 is invisible there.
- **A readiness probe on everything that receives traffic.**
- **Keep comments true.** The manifest's comments named the empty API key (harmless), and missed
  the Service port (broken), like the misleading comments on Day 5.

### Comparison with the reference solution

| | Reference | Mine |
|---|---|---|
| Issues named | 4: image, probe port, resources, ConfigMap | 4: image, resources, probe port **and path**, Service port; ConfigMap tested and ruled out |
| Order | ImagePull → CrashLoop → Pending → ConfigMap | as Kubernetes revealed them: ImagePull → Pending (rollout surge) → CrashLoop → Service. On small nodes Pending comes first |
| Probe fix | "Issue 2" snippet: port 3000, `/health`, `initialDelaySeconds: 30` | `/`, port `http` (80), readiness delay 2 s |
| Fixed deployment | `nginx:1.30-alpine`, port 80, probes on `/` with delays 10 s / 5 s | `nginx:1.30.8-alpine`, port `http`, readiness after 2 s |
| ConfigMap | sets `API_KEY: "demo-api-key-12345"`, `DATABASE_URL` to localhost, adds `LOG_LEVEL`, `envFrom` | removed: nginx reads none of it |
| Resources | requests 64 Mi / 50m, limits 128 Mi / 100m | requests 16 Mi / 10m, limits 64 Mi / 100m, from `kubectl top`; worker autotune |
| Service port | changed from 3000 to 80 without mentioning it | named as root cause 4, with the failing request |
| Security | none | Pod Security `baseline` enforced, seccomp, no privilege escalation, no SA token |
| Verification | commands to run by hand | `verify.sh`, `diagnose.sh`, CI that reproduces the failure before fixing it |

Two things in the reference don't hold up when tested:

- **The "Issue 2" fix wouldn't work.** Port 3000 has nothing listening (`netstat` shows only 80),
  and `/health` is a 404 even on the right port. The reference's own fixed deployment uses port 80
  and `/`, so the snippet and the final manifest contradict each other.
- **The "Issue 4" error message is for a different bug.** *couldn't find key API_KEY* happens when
  the key is **missing**. The broken manifest has the key with an empty value, which works. "Fixing"
  it by putting `demo-api-key-12345` into a ConfigMap fixes nothing and models the wrong habit:
  secrets go into Secrets.

The reference's sample output (three pods in `ImagePullBackOff`, `CrashLoopBackOff` and `Pending`
at the same time) is a good teaching picture, but a single Deployment shows one stage at a time, and
which one comes first depends on the node size.

### Learnings

- **Kubernetes shows one problem at a time.** Each failing stage hides the ones after it, so "fix,
  apply, look again" is the method. The first symptom is rarely the one in the ticket.
- **Events first, then logs.** For scheduling and image problems there are no logs at all.
  `kubectl logs --previous` matters once containers restart.
- **`CrashLoopBackOff` with exit code 0 is the kubelet's doing**, not the app's. Look at the last
  state's reason and the `Unhealthy` / `Killing` events before reading application code.
- **A request reserves capacity even if the container never starts.** A rollout needs room for
  old and new pods at the same time.
- **"Too much" is relative.** 8 CPUs fit on my 10-CPU kind node and stayed `Pending` on GitHub's
  4-CPU runner. A bug that depends on cluster size passes in one environment and fails in the next.
- **Test checks against old state, not only fresh state.** A log check that passes on a pod that's
  seconds old can fail on one that's been running for ten minutes.
- **`Running` and `Ready` don't mean reachable.** The Service port bug was only visible with a real
  request, which is why `verify.sh` ends with one.
- **Ephemeral debug containers** answer questions about an image without changing the Deployment.
- **Check the comments too.** Two of the manifest's four hints were right, one was harmless, and
  the broken Service port had no comment at all.

## Resources

- [Debug pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-pods/) ·
  [Debug running pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/)
  (ephemeral containers)
- [Pod lifecycle: phases and container states](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/)
- [Liveness, readiness and startup probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/)
- [Resource management for pods and containers](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/)
- [metrics-server](https://github.com/kubernetes-sigs/metrics-server) ·
  [nginx Docker image](https://hub.docker.com/_/nginx) (entrypoint scripts, worker autotune)
