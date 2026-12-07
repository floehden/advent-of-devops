# Day 08 – Deploy a Small App on Kubernetes

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-8>
> **Difficulty:** Intermediate · **Topic:** Kubernetes

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Days 1–5 ended with a container that runs well under `docker run`. Day 8 hands that container to
**Kubernetes**, which takes over the things `docker run` leaves to you:

- **Desired state instead of commands.** You describe "3 copies of this image, reachable on port 80".
  Kubernetes keeps comparing that with reality and corrects every difference, whether a crashed
  process, a deleted pod or a lost node.
- **Traffic only to pods that can handle it.** Health checks decide whether a pod gets requests
  and whether it needs a restart.
- **Configuration outside the image.** The same image runs with different settings per environment.

The page asks for a Deployment, a Service, a ConfigMap and health checks. The goal here is to
also **prove** each target with a script that runs locally and in CI, not only by looking at
`kubectl get pods` once.

## Today's Challenge

### Scenario

You have a containerized application that runs perfectly with Docker, but you need to deploy it to
Kubernetes for better scalability, self-healing and orchestration.

### Task

Deploy a Node.js application to Kubernetes with proper configuration.

### Requirements

- [x] Create a Kubernetes Deployment
- [x] Expose the application via a Service
- [x] Configure environment variables with a ConfigMap
- [x] Add health checks (liveness and readiness probes)
- [x] Verify the application is running and accessible

### Targets

- [x] Application deployed to Kubernetes
- [x] Service routes traffic to pods
- [x] Health checks working
- [x] Application accessible via LoadBalancer or NodePort
- [x] Multiple replicas running

### Sample app

An Express app ([`app/app.js`](app/app.js)) with four endpoints:

| Endpoint | Answers |
|---|---|
| `GET /` | app name and version (from environment variables), hostname (= pod name), uptime |
| `GET /health` | `200 healthy`, or `503` after the toggle |
| `GET /ready` | `503 not ready` for the first 5 seconds (simulated warm-up), then `200 ready` |
| `POST /health/toggle` | flips `/health` between healthy and unhealthy, for testing the liveness probe |

The page also provides the `Dockerfile` (node:24-alpine, `npm ci --omit=dev`, `USER node`) and
`package.json` (Express `^4.18.0`).

### Validation (from the page)

- All pods `Running` and `1/1` ready; `kubectl describe pod` shows the probes.
- Liveness: `POST /health/toggle` inside a pod, then watch the pod restart.
- Load balancing: 10 requests show different pod hostnames.
- Scaling: scale to 5 replicas, then down to 2.

"Advanced features" on the page: a HorizontalPodAutoscaler (CPU 70 %, 3–10 replicas) and an
Ingress for HTTP routing.

### Best practices (from the page)

| Do | Don't |
|---|---|
| Use namespaces | Run as root |
| Set resource limits | Use the `:latest` tag |
| Add health checks | Skip health checks |
| Use ConfigMaps | Hardcode config |
| Label everything | Forget resource limits |
| Use rolling updates | |

## Key concepts

### Deployment → ReplicaSet → Pod

A **Pod** is one or more containers that share a network address. You almost never create pods
directly: a pod that dies stays dead. A **ReplicaSet** keeps a fixed number of identical pods
running. A **Deployment** manages ReplicaSets: each change to the pod template (new image, new
config) creates a new ReplicaSet, and the Deployment shifts pods from the old one to the new one
step by step. That's the rolling update, and the old ReplicaSet is what `kubectl rollout undo`
goes back to.

```text
Deployment demo-app ──▶ ReplicaSet demo-app-786cdc7bd7 ──▶ Pod demo-app-786cdc7bd7-8hpgg
   (desired state)         (one per pod template)           Pod demo-app-786cdc7bd7-clskk
                                                            Pod demo-app-786cdc7bd7-ft84w
```

The pod names show this: `<deployment>-<pod template hash>-<random>`.

### Service: a stable address for changing pods

Pods come and go, and each gets a new IP. A **Service** is a fixed virtual IP and DNS name
(`demo-app.demo-app.svc.cluster.local`) that forwards to all pods matching its **label selector**,
but only those that are **ready**. The current list is in an **EndpointSlice**
(`kubectl get endpointslices -n demo-app`). The forwarding itself is done by kube-proxy on every
node, per connection.

| Type | Reachable from | Used here |
|---|---|---|
| `ClusterIP` | inside the cluster only | (included in the others) |
| `NodePort` | every node's IP on a port 30000–32767 | ✅ port 30080, mapped to `localhost:8080` by kind |
| `LoadBalancer` | an external load balancer, created by the cloud provider | no cloud here: `EXTERNAL-IP` stays `<pending>` |

### Liveness vs. readiness (vs. startup)

| Probe | Question | On failure | Here |
|---|---|---|---|
| **Readiness** | Should this pod get traffic right now? | removed from the Service, **not** restarted | `GET /ready` every 2 s |
| **Liveness** | Is the process stuck beyond repair? | container restarted | `GET /health` every 5 s, 3 failures |
| Startup | Has a slow app finished starting? | holds back the other two until it succeeds | not needed: `/health` answers immediately |

The common mistake is making liveness check too much. If `/health` checked the database, a
database outage would restart every pod in a loop, which doesn't fix the database and adds a cold
start on top. Liveness should only fail when a restart helps.

### Graceful shutdown

When a pod is deleted (rollout, scale-down, node drain), two things happen **at the same time**:
the kubelet starts stopping the container, and the endpoint controller removes the pod from the
Service. kube-proxy on every node needs a moment to learn about the removal. If the app closes its
port immediately, requests still arriving in that moment fail. So the order is:

1. `preStop` hook: wait 5 seconds while the Service stops sending new requests.
2. `SIGTERM`: the app stops accepting connections, finishes open requests and exits.
3. After `terminationGracePeriodSeconds` (30 s): `SIGKILL`, for apps that don't exit by then.

Node.js running as PID 1 has **no default handler for SIGTERM**: the signal is simply ignored. The
sample app doesn't handle it, so every pod stop would wait for the full 30 seconds and end in
`SIGKILL`. This is the one change made to `app.js`.

### ConfigMaps don't reach running pods

Environment variables from a ConfigMap are read **once, at container start**. Editing the ConfigMap
changes nothing for running pods. Here kustomize's `configMapGenerator` names the ConfigMap after
its content (`demo-app-config-gdt4m5778d`). A change produces a new name, the Deployment's pod
template references the new name, and that triggers a normal rolling update.

### Requests and limits

- **Requests** are what the scheduler reserves on a node. A pod only lands where its requests fit.
- **Limits** are the ceiling. A container above its **memory** limit is killed (`OOMKilled`). Above
  its **CPU** limit it's throttled, not killed.

### Pod Security Admission

A namespace label `pod-security.kubernetes.io/enforce: restricted` makes the API server reject
every pod that doesn't run as non-root, without privilege escalation, with all capabilities dropped
and a seccomp profile. "Don't run as root" becomes something the cluster checks, not something
everybody has to remember.

## Where our setup differs from the page

| Topic | Page | Here | Why |
|---|---|---|---|
| Local cluster | Minikube, `eval $(minikube docker-env)` | kind, 1 control plane + 2 workers, `kind load docker-image` | same tool locally and in CI ([helm/kind-action](https://github.com/helm/kind-action)); more than one node to spread the replicas |
| Applying | four `kubectl apply -f`, or `all-in-one.yaml` | `kubectl apply -k k8s/` (kustomize, built into kubectl) | one command, right order, no second copy of every manifest; `kubectl kustomize k8s/` prints the "all-in-one" |
| Service | `LoadBalancer` ("use NodePort for local clusters") | `NodePort` 30080 → `localhost:8080` | no cloud load balancer in kind |
| Labels | `app: demo-app` | `app.kubernetes.io/name: demo-app` and the other [recommended labels](https://kubernetes.io/docs/concepts/overview/working-with-objects/common-labels/) | so the page's `-l app=demo-app` becomes `-l app.kubernetes.io/name=demo-app` |
| HPA | in "Advanced features" | not included | needs metrics-server, and conflicts with the page's own `kubectl scale` test (the HPA would scale back). Day 16 is about autoscaling |
| Ingress | in "Advanced features" | not included | needs an ingress controller in the cluster; the NodePort already covers "accessible" |

## Tools

| Tool | Version | Install |
|---|---|---|
| Docker (OrbStack) | 28.5.1 | – |
| kind | 0.34.0-alpha locally, 0.33.0 in CI; node image `kindest/node:v1.37.0` pinned by digest in both | `brew install kind` |
| kubectl | 1.37.3 (upgraded from 1.34.1: 3 minor versions behind the cluster, outside the supported ±1 skew) | `brew install kubernetes-cli` |
| kubeconform | 0.8.0 | `brew install kubeconform` |
| Trivy | 0.77.0 | `brew install trivy` |
| shellcheck | 0.12.0 | `brew install shellcheck` |
| jq | 1.8.1 | `brew install jq` |

Actions: `helm/kind-action` v1.15.2 and `aquasecurity/trivy-action` v0.36.0, pinned to commit SHAs.

## How to verify

From `day-08/`:

```bash
# Cluster, then wait until every node is Ready before scheduling pods (see "Results")
kind create cluster --config kind-config.yaml
kubectl wait --for=condition=Ready nodes --all --timeout=120s

# Image: built locally and copied into the nodes; no registry involved
docker build -t demo-app:1.0.0 app/
kind load docker-image demo-app:1.0.0 --name advent-day08

# Deploy
kubectl apply -k k8s/
kubectl -n demo-app rollout status deployment/demo-app

# Use it
curl -s localhost:8080/ | jq .
kubectl -n demo-app get pods,svc,endpointslices -o wide

# Every target and validation from the page, automated (takes about 90 s)
./verify.sh

# Static checks (also in CI)
kubectl kustomize k8s/ | kubeconform -strict -summary -kubernetes-version 1.37.0 -
trivy config --severity HIGH,CRITICAL --exit-code 1 .
shellcheck verify.sh

# Clean up
kind delete cluster --name advent-day08
```

`kind create cluster` switches kubectl's current context to `kind-advent-day08`. `verify.sh` names
its context explicitly (`KUBE_CONTEXT`, default `kind-advent-day08`), so it never runs against
another cluster by accident.

## My solution

### Files

```text
day-08/
├── app/
│   ├── app.js              # sample app + graceful shutdown on SIGTERM
│   ├── package.json        # unchanged from the page
│   ├── package-lock.json   # needed by npm ci (express 4.22.3)
│   ├── Dockerfile          # page's Dockerfile, USER 1000 instead of USER node
│   └── .dockerignore
├── k8s/
│   ├── kustomization.yaml  # namespace, labels, ConfigMap generator
│   ├── namespace.yaml      # demo-app, Pod Security "restricted" enforced
│   ├── app-config.env      # APP_NAME, VERSION → ConfigMap demo-app-config-<hash>
│   ├── deployment.yaml     # 3 replicas, probes, resources, securityContext, preStop
│   ├── service.yaml        # NodePort 30080
│   └── pdb.yaml            # PodDisruptionBudget: at most 1 pod evicted at a time
├── kind-config.yaml        # 1 control plane + 2 workers, port 30080 → localhost:8080
└── verify.sh               # automated checks
```

CI: [`.github/workflows/day-08-kubernetes.yml`](../.github/workflows/day-08-kubernetes.yml). It runs
a `lint` job (kubeconform, Trivy, shellcheck) and a `deploy` job: build the image, create a kind
cluster with the same config, apply, run `verify.sh`, and print pods, events and logs on failure.

### Design decisions

- **Readiness every 2 s, no `initialDelaySeconds` anywhere.** The app tells us when it's ready, so
  there's nothing to guess. A fixed initial delay is either too short (restarts during a slow start)
  or too long (slow rollouts). With readiness every 2 s, the pods became ready 6–7 s after starting,
  1–2 s after the 5 s warm-up. Liveness has 3 × 5 s of tolerance, which covers the time until the server
  listens.
- **Probes use the named port `http`**, and the Service's `targetPort` does too. The number is
  written once, in `containerPort`.
- **`PORT` is not in the ConfigMap.** The page puts it there, but it must match `containerPort`
  and both probes. In a ConfigMap, someone could change it without them and the pods would never
  become ready. It's set next to `containerPort` in the Deployment instead.
- **`maxSurge: 1`, `maxUnavailable: 0`.** A rollout never has fewer ready pods than replicas. It
  costs one extra pod of capacity during the rollout.
- **`imagePullPolicy: IfNotPresent` with a fixed tag.** The image exists only in the nodes'
  containerd, not in a registry. With a fixed tag, "not present" really means "not loaded yet".
- **Requests 50m CPU / 64 Mi, limits 500m / 128 Mi.** The pods use 22–26 MiB of memory at rest
  (`memory.current` of their cgroup).
  The memory limit protects the node. The CPU limit is a judgment call: it's in because the page
  asks for limits, but CPU limits throttle even when the node is idle, and many teams set only
  requests.
- **The selector uses only `app.kubernetes.io/name`.** Selectors can't be changed after creation.
  Version or `part-of` labels in the selector would make the Deployment impossible to update.
- **Topology spread with `ScheduleAnyway`.** Prefer different nodes for the replicas, but still
  start on a single-node cluster.
- **`automountServiceAccountToken: false`.** The app never calls the Kubernetes API, so the pod
  doesn't get a token it could leak.
- **`POST /health/toggle` stayed in the app.** It's a test endpoint from the page and the
  verification needs it. In a real app it shouldn't exist: through the Service, anyone who can reach
  the app can make every pod restart.

### Results

`./verify.sh` against a fresh cluster (shortened):

```text
== Deployment
  PASS 3 of 3 replicas ready
== Service routes traffic to the pods
  PASS GET / answers with APP_NAME from the ConfigMap: Advent Demo App
  PASS GET /health: healthy
  PASS GET /ready: ready
== Load balancing
          7 demo-app-786cdc7bd7-bkst7
         13 demo-app-786cdc7bd7-bmdjr
         10 demo-app-786cdc7bd7-msfqs
  PASS 30 requests reached 3 of 3 pods
== Readiness probe keeps traffic away during startup
  PASS demo-app-786cdc7bd7-bkst7 became ready 7 s after its container started (app warm-up: 5 s)
== Liveness probe restarts an unhealthy container
  PASS demo-app-786cdc7bd7-bkst7 now answers /health with 503
  PASS kubelet restarted the container after 21 s (restart count 0 -> 1)
       event: Liveness probe failed: HTTP probe failed with statuscode: 503
  PASS the restarted container is healthy again (the flag was only in memory)
== Self-healing: a deleted pod is replaced
  PASS demo-app-786cdc7bd7-bkst7 deleted, 3 of 3 ready again after 7 s
== Scaling
  PASS scaled up: 5 of 5 ready
  PASS scaled down: 2 of 2 ready
  PASS kubectl apply -k restored the manifest's replicas: 3 of 3 ready
== Pod Security: the namespace rejects pods that run as root
  PASS rejected: violates PodSecurity "restricted:latest"
== Rolling update without failed requests
  PASS 360 requests during a 29 s rollout, 0 failed
```

From nothing to all checks passed takes about 2 minutes: about 30 s until all three nodes are
Ready, about 7 s for the first rollout, about 85 s for `verify.sh`.

**CI** ([run 47906437976](https://github.com/floehden/advent-of-devops/actions/runs/47906437976)):
green, 2 min 51 s in total. Both jobs start in parallel; `lint` (kubeconform, Trivy, shellcheck)
takes 10 s, `deploy` 2 min 46 s:

| Step in `deploy` | Duration |
|---|---|
| Build image | 6 s |
| Create kind cluster (kind-action, waits for the control plane) | 48 s |
| Wait for all nodes | 5 s: the workers really weren't Ready yet when kind-action returned |
| Load image into the nodes | 6 s |
| Deploy + `rollout status` | 7 s |
| `verify.sh` | 86 s: all checks passed, load balancing after one retry (1 s), liveness restart after 20 s, 0 of 491 requests failed during the rollout |

The first run (on the initial commit) failed the load-balancing check, see "What the tools found".
After the fix, GitHub had an Actions incident: the push didn't trigger a run at all, two manual
runs ended in `startup_failure` ("An unexpected error has occurred"), and one hung in `queued`
and couldn't be cancelled. The run above was the next one after that.

Experiments behind the design decisions, each run against the same cluster:

| Experiment | Result |
|---|---|
| Rolling update under load, **without** the `preStop` sleep (2 runs) | 3 of 402 and 3 of 409 requests failed (connection refused); **with** it: 0 of 356 and 0 of 360 |
| Pod deletion: Node server without a SIGTERM handler | 31 s (full grace period, then `SIGKILL`) |
| Pod deletion: the page's setup (`preStop: sleep 15`, no handler) | 33 s |
| Pod deletion: this setup (`preStop` 5 s + handler) | 6 s |
| `docker stop`, without / with the handler | 10.2 s (Docker's grace period) / 0.19 s |
| The page's `USER node` with `runAsNonRoot: true` | `CreateContainerConfigError`: *container has runAsNonRoot and image has non-numeric user (node), cannot verify user is non-root* |
| The page's `imagePullPolicy: Always` with a loaded image | `ErrImagePull`: *pull access denied, repository does not exist* |
| `VERSION=1.0.1` in `app-config.env`, `kubectl apply -k` | new ConfigMap `demo-app-config-g9bhmht876`, Deployment rolled out by itself, all responses `1.0.1` |

### What the tools found

- **kubeconform:** 5 resources valid against the 1.37 schemas.
- **Trivy:** no HIGH or CRITICAL findings, 4 LOW, all left as they are:
  - `DS-0026` *Add HEALTHCHECK to the Dockerfile*: Kubernetes ignores Docker's `HEALTHCHECK`. The
    probes do that job.
  - `KSV-0020/0021` *runAsUser/runAsGroup > 10000*: a high UID avoids overlapping with real users
    on the host if a container ever escapes. The base image's user is 1000. Worth it on shared
    clusters, not here.
  - `KSV-0110` *namespace not set*: Trivy reads `deployment.yaml` by itself. The namespace comes from
    `kustomization.yaml`.
- **shellcheck** found a real bug in `verify.sh`: a `grep -m1` in a pipeline under
  `set -euo pipefail`. If the expected event had been missing, the script would have stopped
  without printing a FAIL. Its other notes (`A && B || C` is not if-then-else) led to a small
  `check` helper. While refactoring I made one more mistake of my own: a `>/dev/null 2>&1` at the
  end of a `check` call silenced the FAIL message as well. The script stopped mid-run without a word,
  which is the reason checks like this need to be watched failing at least once.

Three more things that surfaced along the way:

- **The first fresh cluster put all 3 pods on one node.** `kind create cluster` returned before the
  workers were Ready. The pods waited as Pending, and the first worker to become Ready got all of
  them: topology spread with `ScheduleAnyway` is a preference, not a rule. The scheduler never
  revisits a decision, so the pods stayed there until the next rollout. `kind create cluster --wait`
  doesn't help: it only waits for the control plane node. Hence
  `kubectl wait --for=condition=Ready nodes --all` in the instructions and in CI.
- **The first CI run failed the load-balancing check: 30 of 30 requests reached the same pod.**
  CI starts `verify.sh` the moment `rollout status` returns. At that point the EndpointSlice
  already listed all three pods, but kube-proxy hadn't programmed the last two yet, so every request
  went to the pod that became ready first. Locally there was always some delay in between. "Ready" and
  "reachable through the Service" are a moment apart, so the check now retries for up to 15 s. Right
  after a rollout it needs a second round locally too.
- **`kubectl apply` reports the PDB as `configured` every time**, even when nothing changed. Its
  `metadata.generation` stays at 1 and `kubectl diff -k` is empty, so it's a cosmetic quirk of
  client-side apply, not drift.

### Comparison with the reference solution

The page's solution: `namespace.yaml`, `configmap.yaml`, `deployment.yaml` and `service.yaml`, plus
an optional `all-in-one.yaml`.

| | Reference | Mine |
|---|---|---|
| Applying | four files, or `all-in-one.yaml` | `kubectl apply -k k8s/` |
| Image | `your-registry/demo-app:1.0.0`, `imagePullPolicy: Always` | local `demo-app:1.0.0`, `IfNotPresent` |
| User | page's `USER node`, no `securityContext` | `USER 1000`, `runAsNonRoot`, no privilege escalation, capabilities dropped, read-only root filesystem, enforced by Pod Security `restricted` |
| ConfigMap | `app-config`: `APP_NAME`, `VERSION`, `PORT`, `LOG_LEVEL`, `NODE_ENV`; edited in place | generated with a content hash, so a change rolls out by itself. `PORT` next to `containerPort`, `LOG_LEVEL` left out (the app doesn't read it), `NODE_ENV` in the image |
| Labels | `app: demo-app`, `version: v1` (selector: `app` only) | `app.kubernetes.io/*` (selector: `name` only) |
| Readiness | `/ready`, delay 5 s, every 5 s | `/ready`, no delay, every 2 s |
| Liveness | `/health`, delay 10 s, every 10 s, 3 failures | `/health`, no delay, every 5 s, 3 failures |
| Shutdown | `preStop: exec sleep 15`, app ignores SIGTERM | `preStop: sleep` action 5 s (no shell needed) + SIGTERM handler |
| Resources | requests 100m / 128 Mi, limits 200m / 256 Mi | requests 50m / 64 Mi, limits 500m / 128 Mi |
| Service | `LoadBalancer` ("use NodePort for local clusters") | `NodePort` 30080 + kind port mapping |
| Extras | – | PodDisruptionBudget, topology spread, no service account token, `verify.sh`, CI with a real cluster |

#### Running the reference

I applied the four files unchanged (only in a namespace of their own) to the same cluster, with the
page's original image: sample `app.js` without a SIGTERM handler, `USER node`. Both setups were
measured the same way, with a load generator pod inside the cluster.

| | Reference | Mine |
|---|---|---|
| Unchanged manifests | `ImagePullBackOff` (`your-registry/...` doesn't exist); `EXTERNAL-IP <pending>` | – |
| After the minimum fix (image `demo-app:page`, `IfNotPresent`) | 3/3 running | 3/3 running |
| Rolling restart under load | 0 of 987 requests failed | 0 of 515 requests failed |
| … `rollout status` done after | 23 s | 21 s |
| … last old pod gone after | 54 s | 26 s |
| Liveness failure → container restarted after | **60 s**, exit code 137 (`SIGKILL`) | 16 s, exit code 0 |
| Deleting one pod | 31 s | 6 s |

What this shows:

- **The 15 s `preStop` works** for its purpose: no failed requests during the rollout. (My own run
  without any `preStop` lost 3 requests per rollout, see "Results".)
- **Every stop takes the full 30 s grace period.** After the 15 s sleep, the kubelet sends SIGTERM.
  Node ignores it, so the container is killed with `SIGKILL` 15 s later. Old pods linger, and any
  cleanup in the app never runs.
- **The liveness restart takes a minute.** The `preStop` hook also runs when the kubelet restarts a
  container after failed liveness probes, not only when the pod is deleted. 3 failed probes
  10 s apart, then the 30 s stop. During that whole minute, the broken pod keeps receiving traffic
  because its readiness probe still passes.
- **`all-in-one.yaml` is not the same deployment as the four files.** It has no strategy, resources,
  `preStop`, pull policy or namespace labels, and its ConfigMap has 3 of the 5 keys. Some gaps
  matter less than they look. Without `imagePullPolicy` and with a tag other than `:latest`, the
  default is `IfNotPresent`, so this variant would work with a local image. The default rolling update
  (25 % surge, 25 % unavailable) rounds to exactly `maxSurge: 1`, `maxUnavailable: 0` for 3 replicas.
- **Image name mismatch.** The page builds `demo-app:1.0.0` inside Minikube, but the manifests
  reference `your-registry/demo-app:1.0.0`. Following the page step by step doesn't produce running
  pods without editing the Deployment.
- **Small inaccuracy in the explanation:** a failed liveness probe "restarts the pod". It restarts
  the **container**: the pod keeps its name, IP and node, and its restart count goes up.

The reference covers the four objects the task asks for and gets the rollout strategy right. What
it misses, it misses in the places that only show up when it runs: the image reference, and the
interplay of `preStop`, SIGTERM and the grace period.

### Learnings

- **Probes are about traffic and restarts, not about "health".** Readiness decides who gets
  requests, liveness decides who gets restarted. Mixing them up turns a dependency outage into a
  restart storm.
- **Zero-downtime rollouts need the app's cooperation.** `maxUnavailable: 0` isn't enough: without
  the `preStop` delay a few requests fail on every rollout, and without a SIGTERM handler every pod
  takes the full grace period to die. Both only show up under load, so `verify.sh` measures it.
- **`preStop` runs on every container stop**, including liveness restarts. A long sleep there plus
  an app that ignores SIGTERM turned the reference's liveness restart into a 60-second outage of
  that pod, with traffic still going to it.
- **Node as PID 1 ignores SIGTERM.** True in Docker and in Kubernetes: handle the signal, or use an
  init process (`docker run --init`, tini).
- **A ConfigMap change is not a deployment.** A content hash in the name turns it into one.
- **`runAsNonRoot` needs a numeric `USER`.** A small Dockerfile detail decides whether a security
  setting works at all.
- **Local clusters are good enough to test real behavior**: rolling updates, probes, Pod Security.
  The same kind config in CI makes "works on my cluster" reproducible.
- **Verification scripts need to be seen failing.** A check that can't print FAIL looks exactly
  like one that passes.

## Resources

- [Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/) ·
  [Services](https://kubernetes.io/docs/concepts/services-networking/service/) ·
  [ConfigMaps](https://kubernetes.io/docs/concepts/configuration/configmap/)
- [Liveness, readiness and startup probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/)
- [Pod lifecycle: termination](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/#pod-termination) ·
  [container lifecycle hooks](https://kubernetes.io/docs/concepts/containers/container-lifecycle-hooks/)
- [Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
- [Kustomize `configMapGenerator`](https://kubectl.docs.kubernetes.io/references/kustomize/kustomization/configmapgenerator/)
- [kind](https://kind.sigs.k8s.io/) and its [LoadBalancer docs](https://kind.sigs.k8s.io/docs/user/loadbalancer/) ·
  [kubeconform](https://github.com/yannh/kubeconform)
