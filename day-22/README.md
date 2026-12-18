# Day 22 – Run a Local Cluster

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-22>
> **Difficulty:** Beginner · **Topic:** Kubernetes

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

A local Kubernetes setup for daily development, built twice: once with **kind**, once with
**k3d**. The same app, the same Gateway, the same registry and the same dev loop run on both, so
the differences between the two tools show up in what had to change and in measured numbers.

```
            app/ (Node.js)          k8s/base + k8s/dev (kustomize)
                 │  skaffold dev  /  tilt up
                 │  build ──► push localhost:5001/hello ──► deploy
                 │  save a file in app/src ──► copied into the running pods ──► node --watch restarts
                 ▼
        day22-registry (registry:3 on 127.0.0.1:5001, shared by both clusters)
          │ containerd hosts.toml                         │ k3s registries.yaml
          ▼                                               ▼
 kind: control plane + 2 workers                  k3d: k3s server + 2 agents
 127.0.0.1:8080 ─► NodePort 30080                 127.0.0.1:8081 ─► k3d load balancer
                ─► NGINX (Gateway dev-gateway)                   ─► ServiceLB :80 ─► NGINX
                ─► HTTPRoute hello.local                         ─► same Gateway and route
                ─► hello, 2 replicas                             ─► same app
```

[verify.sh](verify.sh) checks both clusters and measures the dev loop: how long a saved file takes
to reach every replica, and how many requests fail meanwhile. [compare.sh](compare.sh) measures
the two tools side by side, and [verify-page.sh](verify-page.sh) runs the page's own scripts and
configs on kind and on k3d.

## Today's Challenge

### Description

Cloud Kubernetes clusters cost money and are slower for development. Set up a local cluster on
your machine for fast, free Kubernetes development and testing.

### Task

Set up a local Kubernetes cluster for development: install a local Kubernetes tool
(Minikube/Kind/k3d), create a functional cluster, deploy a test application, configure a local
development workflow, and route traffic to the app with the Gateway API.

### Targets

- [x] Local cluster running: kind and k3d, each with a control plane and two workers
- [x] kubectl configured: one context per cluster (`kind-advent-day22`, `k3d-advent-day22`);
  setup.sh leaves your current context alone
- [x] Application deployed and accessible: two replicas behind a Service, on both clusters
- [x] Gateway routing hello.local to the app: NGINX Gateway Fabric, `curl -H 'Host: hello.local'`
  on 127.0.0.1:8080 (kind) and :8081 (k3d)
- [x] Fast development iteration: a saved file reaches every replica in 0.7–1.7 s without new
  pods; a rebuild with new pods takes 7–14 s (see [Results](#results))

### Sample app (from the page)

[page/test-app.yaml](page/test-app.yaml): a Namespace `demo`, a Deployment of
`gcr.io/google-samples/hello-app:1.0` with two replicas, a Service, a Gateway `hello-gateway` and
an HTTPRoute for `hello.local`.

### Solution and validation (from the page)

- **Clusters**: [Minikube](page/minikube-setup.sh), [kind](page/kind-setup.sh) (with a config that
  maps NodePort 30080 to port 80 on your machine) and [k3d](page/k3d-setup.sh) (Traefik off).
- **Gateway** ([page/gateway.sh](page/gateway.sh)): Gateway API CRDs and NGINX Gateway Fabric
  2.8.0 with Helm, as a NodePort on kind and a LoadBalancer on Minikube and k3d.
- **Dev workflow**: [page/skaffold.yaml](page/skaffold.yaml) with file sync,
  [page/Tiltfile](page/Tiltfile) with live update, a local registry for
  [kind](page/registry-kind.sh) and Minikube's Docker daemon for [Minikube](page/registry-minikube.sh).
- **Helper scripts**: [page/start-cluster.sh](page/start-cluster.sh) and
  [page/stop-cluster.sh](page/stop-cluster.sh) for all three tools.
- **Result and validation**: [page/result.sh](page/result.sh), [page/use-gateway.sh](page/use-gateway.sh)
  and a [health check](page/health-check.sh) (nodes, system pods, a test pod, service network,
  DNS).

## Key concepts

### kind and k3d: nodes as containers

Both tools run each Kubernetes node as a Docker container. What runs inside differs:

| | kind | k3d |
|---|---|---|
| Inside a node | a full node image: systemd, containerd, kubelet; set up with kubeadm, like a real cluster | k3s: one binary with the API server, controller, scheduler, kubelet and containerd |
| Kubernetes | upstream, unchanged; much of Kubernetes' own CI runs on kind | k3s, a certified distribution: the same APIs, SQLite instead of etcd on a single server |
| Comes with | CoreDNS, kindnet (CNI), local-path storage | CoreDNS, flannel, local-path storage, metrics-server, ServiceLB, Traefik, a Helm controller, and since 1.37 the Gateway API CRDs |
| `type: LoadBalancer` | stays pending (cloud-provider-kind is a separate tool) | ServiceLB answers on every node |
| Ports from your machine | `extraPortMappings`, fixed when the cluster is created | a load balancer container (NGINX) in front of the nodes; ports can be added later |
| Images | `kind load docker-image` copies an image into every node, or a registry | `k3d image import`, or a registry (`k3d registry create` can make one) |

Minikube (not built here; the page covers it) runs one node in a VM or a container by default and
adds features as addons; a LoadBalancer Service gets an address only while `minikube tunnel` runs.

### Getting a request into the cluster

A Service inside the cluster isn't reachable from your machine. Both clusters here end at the
same NGINX proxy, but take different routes to it:

- **kind**: kind maps 127.0.0.1:8080 to port 30080 on the control-plane container. NGINX Gateway
  Fabric's proxy Service is a NodePort on 30080, with `externalTrafficPolicy: Cluster`, so the
  control plane forwards to the proxy pod on whichever node it runs.
- **k3d**: k3d maps 127.0.0.1:8081 to port 80 of its load balancer container, which forwards to
  port 80 on the nodes. There, k3s' ServiceLB answers for the proxy Service of type LoadBalancer.

kind needs the port decided at creation time; k3d needs Traefik switched off, because it would
take port 80 too.

### Getting an image into the cluster

An image built on your machine isn't in the cluster: each node has its own containerd with its
own images. Two ways in:

- **Load** it into every node (`kind load docker-image`, `k3d image import`): no registry, but
  every change copies the whole image to every node.
- **Push** it to a registry the nodes can pull from: only changed layers move.

The catch with a local registry is the name. `localhost:5001/hello` means the registry on your
machine to Docker on your machine, but *inside a node* localhost is the node. So each node needs
to know that localhost:5001 is really the registry container:

- **kind**: containerd's `config_path` (one patch in [kind-config.yaml](kind-config.yaml)) plus a
  `hosts.toml` per node that points `localhost:5001` at `http://day22-registry:5000`.
- **k3d**: a `registries.yaml` mirror for k3s, written by k3d from
  [k3d-config.yaml](k3d-config.yaml).

The registry container joins both clusters' Docker networks, and a ConfigMap
`kube-public/local-registry-hosting` ([KEP-1755](https://github.com/kubernetes/enhancements/tree/master/keps/sig-cluster-lifecycle/generic/1755-communicating-a-local-registry))
tells tools such as Tilt where to push. With that, the image name is the same on both clusters.

### The Gateway API instead of Ingress

Ingress NGINX was retired in March 2026. The Gateway API splits what an Ingress did into roles:
a **GatewayClass** names the implementation (`nginx`, created by NGINX Gateway Fabric), a
**Gateway** owns the listener (port 80, `*.local`), and an **HTTPRoute** belongs to the app and
attaches to the Gateway.

Here the Gateway lives in its own namespace `gateway`, like a platform team would run it, and
`allowedRoutes` only admits routes from namespaces labelled `day22.dev/gateway-routes: allowed`.
A route from any other namespace gets `Accepted: False, NotAllowedByListeners`; verify.sh tries
one.

### The inner loop: sync instead of rebuild

The page's two patterns:

```
build image → push → restart pods → test                  (a rebuild: seconds to minutes)
save file  → copy into the running container → restart the process → test   (a sync)
```

Skaffold calls it **file sync**, Tilt **live update**. Both copy the changed file into every
running container of the app with `kubectl exec ... tar`; the app has to notice by itself. Here
the dev image runs `node --watch`, which restarts the process when a file under `src/` changes.
A change outside the sync rules (Dockerfile, package.json) still rebuilds the image and replaces
the pods.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Clusters | one of Minikube, kind, k3d | kind **and** k3d, same shape, side by side | to compare them on the same app; Minikube is not built |
| Versions | latest kind, k3d's default k3s (v1.35.5), NGINX Gateway Fabric 2.8.0 | kind v0.33.0 with Kubernetes v1.37.0, k3s v1.37.4, NGF 2.9.2, Skaffold 2.26.0, Tilt 0.38.0, all pinned in [tools.sh](tools.sh) with checksums | the page says "match production K8s version" but doesn't pin any |
| Host ports | 80 (kind), 8080 (k3d) | 8080 (kind), 8081 (k3d), on 127.0.0.1 only | no root, no clash, both clusters at once, not reachable from the network |
| Registry | port 5000; kind only; `docker network connect` | port 5001, both clusters, per-node registry config, KEP-1755 ConfigMap | 5000 is AirPlay on macOS; without the node config, pods can't pull (see [Comparison](#comparison-with-the-reference-solution)) |
| App | `hello-app:1.0` (amd64 only) | a small Node.js app in [app/](app/), with tests, built for the machine's architecture | the dev loop needs source code to change |
| Gateway | one per app, in the app's namespace | one shared Gateway in `gateway`, routes from labelled namespaces only | the Gateway API's role split; the HTTPRoute is the app's |
| Manifests | plain YAML | kustomize: [k8s/base](k8s/base/) hardened, [k8s/dev](k8s/dev/) with one exception (writable root filesystem for sync) | dev and prod differ in one visible place |
| Skaffold, Tilt | one of them, for an app the page doesn't show | both, for the same app and manifests | to compare them |
| CRDs on k3d | installed from NGINX Gateway Fabric | k3s' own (v1.7.0, the version NGF 2.9.2 expects) | k3s 1.37 installs them itself; installing them again races with it |

## Tools

| Tool | Version | For |
|---|---|---|
| kind | 0.33.0, node image v1.37.0 | cluster 1 |
| k3d, k3s | 5.9.0, v1.37.4+k3s1 | cluster 2 |
| registry | 3.1.4 | local image registry |
| NGINX Gateway Fabric, Gateway API | 2.9.2, v1.7.0 | Gateway controller and CRDs |
| Skaffold, Tilt | 2.26.0, 0.38.0 | dev loop |
| kubectl, Helm | 1.37.3, 4.3.3 | |
| Node.js | 24 (Alpine, pinned by digest) | the app |

## How to verify

```bash
cd day-22
./setup.sh both          # tools, registry, kind and k3d, Gateway API, NGF, Gateway (about 2 minutes)
. ./env.sh               # pinned CLIs first in PATH

skaffold dev --kube-context kind-advent-day22    # edit app/src/message.js, watch it change:
curl -H 'Host: hello.local' http://127.0.0.1:8080/
tilt up --context k3d-advent-day22               # the same on k3d, port 8081

./verify.sh              # both clusters, about 6 minutes; ./verify.sh kind for one
./mutate.sh no-upstream-policy   # then ./verify.sh kind must fail; also page-sync-dest,
./mutate.sh restore              #   open-gateway, no-registry-mirror

./setup.sh down          # both clusters and the registry
./verify-page.sh         # the page's scripts on kind and k3d (needs ports 80 and 8080 free)
./compare.sh             # kind vs k3d, measured
```

Requires Docker, kubectl, Helm, curl, perl and python3; [tools.sh](tools.sh) installs kind, k3d,
minikube, Skaffold and Tilt into `.bin`. [env.sh](env.sh) keeps Skaffold's and Tilt's state in
`.state` with their usage reporting off.

---

## My solution

### Files

| File | What |
|---|---|
| [kind-config.yaml](kind-config.yaml), [k3d-config.yaml](k3d-config.yaml) | the two clusters, same shape |
| [setup.sh](setup.sh) | registry, cluster, registry config in the nodes, Gateway API, NGF, the shared Gateway; safe to run again |
| [platform/](platform/) | the Gateway, NGF values for kind (NodePort) and k3d (LoadBalancer) |
| [app/](app/) | the Node.js app: `dev` and `prod` targets in one Dockerfile, tests |
| [k8s/base/](k8s/base/), [k8s/dev/](k8s/dev/) | Namespace, Deployment, Service, HTTPRoute, UpstreamSettingsPolicy; the dev overlay |
| [skaffold.yaml](skaffold.yaml), [Tiltfile](Tiltfile) | the dev loop with each tool; `skaffold run -p prod` for the prod image |
| [verify.sh](verify.sh), [mutate.sh](mutate.sh) | check both clusters and the dev loop; break on purpose |
| [compare.sh](compare.sh) | kind vs k3d, measured |
| [verify-page.sh](verify-page.sh), [page-app/](page-app/) | run the page's scripts; the smallest app that fits its Skaffold and Tilt configs |
| [tools.sh](tools.sh), [env.sh](env.sh) | pinned CLIs with checksums; PATH and tool state |
| [page/](page/) | the page's code blocks, unchanged |

### Design decisions

- **Two clusters, one of everything else.** The app, manifests, Gateway, registry and dev tools
  are the same on kind and k3d. What differs is in two config files, two NGF values files and a
  few lines in setup.sh, and that's the comparison.
- **A registry, not `kind load`.** Pushing moves changed layers once; loading copies the whole
  image into every node on every change. One registry serves both clusters, and the image name
  is `localhost:5001/hello` everywhere.
- **The Gateway belongs to the platform, the route to the app.** Skaffold and Tilt deploy and
  delete the app with its HTTPRoute; the Gateway stays. `allowedRoutes` decides who may attach.
- **Dev differs from prod in one visible place.** k8s/base has a read-only root filesystem and
  passes Trivy; k8s/dev patches exactly that, because sync writes into the container. The prod
  profile deploys base with the prod image, and verify.sh checks both.
- **Pinned and checked tools, no home-directory state.** tools.sh downloads exact versions and
  checks them against SHA-256 sums written in the script. Skaffold would otherwise write
  `~/.skaffold` and send usage data by default; env.sh moves its state (and Tilt's) into `.state`
  and turns both reports off.
- **Your kubectl context stays yours.** `kind create cluster` always switches the current
  context; setup.sh switches it back. k3d is told not to switch.

### Results

On a MacBook (Apple silicon, OrbStack, 10 CPUs and 23.5 GiB for Docker), `verify.sh` passes
**73 of 73** on both clusters in about 6 minutes.

The dev loop, measured by verify.sh: the time from saving a file until 8 requests in a row through
the Gateway return the change, with a second loop sending requests without pause the whole time.

| | kind, Skaffold | kind, Tilt | k3d, Skaffold | k3d, Tilt |
|---|---|---|---|---|
| first deploy (`skaffold run`, `tilt ci`) | 12.3 s | 4.5 s | 6.1 s | 2.8 s |
| sync: a change in app/src on every replica | 1.7 s | 0.7 s | 1.7 s | 0.8 s |
| ... failed requests meanwhile | 2 of 214 | 1 of 172 | 3 of 205 | 1 of 164 |
| rebuild: a change in package.json, new pods serving | 7.8 s | 8.5 s | 6.9 s | 13.6 s |

Both tools sync without new pods; verify.sh compares the pod names. The few failed requests fall
in the moment node restarts in both replicas at once.

**kind vs k3d** ([compare.sh](compare.sh), one cluster at a time, node images pulled before):

| | kind v0.33.0 | k3d v5.9.0 |
|---|---|---|
| Kubernetes | v1.37.0 | v1.37.4+k3s1 |
| node image | 885 MiB | 252 MiB |
| create command returns | 17.0 s | 16.3 s |
| all nodes Ready | 29.4 s | 16.8 s |
| + Gateway API, NGINX Gateway Fabric, Gateway Programmed | 66.3 s | 58.1 s |
| + app deployed (`skaffold run`) | 88.6 s | 62.4 s |
| Docker containers | 3 | 4 (the load balancer) |
| pods, all namespaces | 17 | 12 |
| memory, all containers, after 60 s idle | 1239 MiB | 1063 MiB |
| CPU at idle (100 % = one core) | 30 % | 24 % |
| `kubectl top` | no (no metrics-server) | yes |
| StorageClass | `standard` (local-path) | `local-path` |
| delete | 2.2 s | 3.2 s |

System pods: kind runs etcd, kube-apiserver, kube-controller-manager and kube-scheduler as pods,
plus kindnet and kube-proxy on every node; k3s runs all of that inside the k3s process and adds
metrics-server, a ServiceLB pod per LoadBalancer Service and the Helm job for the Gateway API CRDs.
On the Mac, k3d's nodes are Ready in a bit more than half the time, but most of the lead is gone
once the Gateway is up: on k3d, setup.sh waits for k3s' own Helm job to install the CRDs. On the
GitHub runner (below), k3d stays about 40 s ahead to the end. Either way the bigger differences
are what each cluster brings and the much smaller node image (Docker reports image sizes
differently on OrbStack and on Linux, so compare the two columns, not the two machines).

The full table is in [results/compare-darwin-arm64.md](results/compare-darwin-arm64.md); CI
writes the same table for a GitHub runner into its job summary.

**CI** ([run 50280975105](https://github.com/floehden/advent-of-devops/actions/runs/50280975105),
GitHub runner, x86, 4 CPUs, all four jobs green in 18 minutes):

- verify.sh **73 of 73** on both clusters. Syncs 1.7 s (Skaffold) and 0.8–0.9 s (Tilt), with 3–14
  failed requests out of about 500–660; rebuilds 6.2–8.5 s.
- The mutations: no UpstreamSettingsPolicy 6 checks failed (1265 of 1598 and 1301 of 1491
  requests failed during the sync), the page's sync destination 2, routes from every namespace 1,
  no registry config on the kind nodes 7. After `restore`, 73 of 73 again.
- kind vs k3d on the runner: nodes Ready 52.4 s vs 22.9 s, Gateway Programmed 80.0 s vs 45.3 s,
  app deployed 89.6 s vs 50.7 s, memory 1155 vs 1086 MiB, CPU at idle 16 % vs 9 %.
- verify-page.sh 29 of 29 (no AirPlay on Linux, so one check fewer). On amd64 nodes, hello-app
  runs natively. The pull error shows why the page's registry can't work: the node asks
  `localhost:5000` itself and gets `dial tcp [::1]:5000: connect: connection refused`. The
  health check's curl hung 137 s, as on the Mac.

### What the tests found

- **A sync can take the app offline for 10 seconds.** One Skaffold sync took 12.2 s, the run
  before 1.8 s. Logged request by request: Skaffold copies the file into both pods at
  the same moment, node restarts in both, and NGINX gets "connection refused" from both. With
  NGINX's defaults (`max_fails=1`, `fail_timeout=10s`) it then takes *both* pods out of rotation
  for 10 seconds and answers 502. It happens when a request hits that moment, so with steady
  traffic (a browser tab polling the app) every time: 4 runs of 4, 12.6–13.3 s until the change
  was served, 486–546 of about 740 requests failed. Kubernetes already takes unready pods out of
  the endpoints, so NGINX's own bookkeeping isn't needed: an `UpstreamSettingsPolicy` with
  `maxFails: 0` ([k8s/base/upstream-policy.yaml](k8s/base/upstream-policy.yaml)) brings it to
  2.5 s and 4–5 failed requests. The mutation without it fails verify.sh with 407 of 513 and 419 of
  489 requests failed.
- **k3s 1.37 installs the Gateway API itself.** k3s now ships the Gateway API CRDs (v1.7.0,
  standard channel, the same set NGINX Gateway Fabric installs) through its own Helm chart, which
  takes ownership of them. setup.sh applied NGINX Gateway Fabric's CRDs as well; whether that
  worked depended on which came first. The first k3d setup passed, a later one failed with a
  server-side apply conflict. On k3d, setup.sh now uses k3s' CRDs and fails if their version isn't
  the one NGF expects.
- **`tilt down` keeps namespaces.** It deletes the Deployment, Service and route, and leaves the
  namespace from `k8s_yaml` unless you add `--delete-namespaces`. `skaffold dev` deletes
  everything on Ctrl-C.
- **Skaffold reports usage by default.** Its first run wrote `~/.skaffold/config` with
  `collect-metrics: true` and printed a notice. Tilt has its own analytics. Both are off in
  env.sh.

### My mistakes

- **A guess instead of a log.** The first Tilt sync took 12 s. verify.sh saved the file a fixed
  3 s after the app answered, and I blamed that: Tilt's file watcher might not have been running
  yet. verify.sh now waits for each tool's own ready message ("Watching for changes", "DONE IN"),
  which is better anyway. But the next outlier, on Skaffold, turned out to be the 502 effect
  above, and the Tilt one probably was too; only logging each request showed it.
- **A check that passed for the wrong reason.** The page's registry block ends with
  `kubectl set image deployment/myapp ...` without a namespace. My scaffolding put `myapp` in
  `demo`, so the command failed, and the check "the pod can't pull localhost:5000/myapp" still
  passed: it saw a pull error for the unqualified image `myapp`. The check now requires the pod to
  run exactly `localhost:5000/myapp:latest`, and a separate check requires `set image` to succeed.
- **Editing a script while it ran.** Bash reads a script while it runs; I changed verify-page.sh
  during a background run and that run broke at the changed line (the same lesson as Day 21).
- **Assuming port 5000 blocks Docker on macOS.** It doesn't: `docker run -p 5000:5000` starts,
  and `docker push localhost:5000/...` works, because Docker on macOS pushes from its Linux VM.
  Only tools on the Mac itself, such as `curl http://localhost:5000/v2/`, reach AirPlay instead
  (`403`, `Server: AirTunes`).
- **Sourcing a script to test one function.** To try a function from compare.sh I sourced the
  whole script, which started building a cluster; I stopped it and deleted the cluster. The
  function is now tested on its own, with sample data.
- **Checking right after a deploy.** The second CI run failed "both replicas serve" once and
  "synced without new pods" once: a Deployment can be ready before NGINX's upstream list has
  both pods, and `tilt up` can still be rolling out when the app first answers. verify.sh now
  waits for `rollout status` and for both replicas to answer before it checks or measures.
- **Six nodes on one host.** The third CI run lost a k3d agent at start (`status=restarting`),
  with the kind cluster already running, and k3d rolled the cluster back. The likely cause is
  kind's known issue with inotify limits: Ubuntu allows 128 inotify instances per user, and every
  node's kubelet or k3s takes some. The workflow now raises the limits as kind's documentation
  recommends, and `setup.sh both` warns on Linux when they are low. k3d removed the agent's logs
  on rollback, so the cause isn't proven.
- **`set -e` and a command substitution.** setup.sh waited for k3s' CRDs with
  `have=$(kubectl get crd ...)`; while the CRD didn't exist yet, the failed assignment ended the
  script without a message.

### Comparison with the reference solution

Run on kind and on k3d by [verify-page.sh](verify-page.sh), unchanged: **30 of 30 checks** confirm
the behaviour below (on macOS; the AirPlay check only runs where port 5000 is taken).

| Page | What happened |
|---|---|
| `start-cluster.sh dev kind` / `dev k3d` | works: cluster, NGF 2.8.0, the Gateway answers for hello.local (on port 80 and 8080) |
| `start-cluster.sh` a second time | exits with an error: `kind create cluster` finds the cluster already there (and `helm install` would fail next, it doesn't upgrade an existing release); setup.sh here can run any number of times |
| `hello-app:1.0` | an amd64-only image; on Apple silicon it runs under emulation |
| k3d's Kubernetes | k3s v1.35.5, k3d's default, two minor versions behind kind's v1.37.0 |
| Health check: `kubectl exec test -- curl http://kubernetes.default.svc.cluster.local` | hangs 135 s, then fails: the API server listens on 443 (HTTPS), and curl has no timeout |
| Health check: `kubectl run dnstest ...` then `kubectl exec dnstest -- nslookup` | fails at once: `container not found`, the pod isn't running yet |
| Registry for kind | the push to localhost:5000 works, but the pod can't pull `localhost:5000/myapp`: inside a node, localhost is the node, and the page doesn't configure containerd. `kubectl set image` without `-n` needs `myapp` in `default`. On macOS, port 5000 is also the AirPlay Receiver |
| skaffold.yaml | valid and builds; but `sync` with `dest: /app/src` puts `src/message.js` at `/app/src/src/message.js`, so the running app never sees a change (`dest` is a directory the path is appended to) |
| Tiltfile | `tilt ci` fails: `Image for ref "myapp" has already been defined` (two `docker_build` calls for one image) |
| `stop-cluster.sh` | deletes kind and k3d clusters, but only *stops* a Minikube cluster |

What the page gets right: the Gateway API instead of the retired Ingress NGINX, NGINX Gateway
Fabric's NodePort setup for kind with `externalTrafficPolicy: Cluster`, Traefik off on k3d, a
local registry instead of reloading images, and file sync for the inner loop.

### Learnings

- **kind is Kubernetes, k3d is a ready-to-use distribution.** kind brings upstream Kubernetes
  and little else, so what you add is what you'd add in production. k3s brings a load balancer,
  metrics, an ingress controller and now the Gateway API CRDs, which is convenient until one of
  them collides with what you install yourself.
- **Localhost is the trap of local clusters.** Ports, registries, image names: every "localhost"
  means a different machine depending on whether it's read by your shell, Docker's VM, a node
  container or a pod.
- **A dev loop is a load test in miniature.** Restarting every replica at once is something a
  rollout never does, and it found a proxy default that turns a one-second restart into ten
  seconds of 502s.
- **Measure under traffic.** Eight syncs without traffic: no failure. With a polling loop: four
  outages in four runs.
- **Dev tools have opinions about your machine.** One switches your kubectl context, one writes to
  your home directory and reports usage, one keeps namespaces. Knowing that is part of setting
  them up.

## Resources

- kind: [quick start](https://kind.sigs.k8s.io/docs/user/quick-start/),
  [local registry](https://kind.sigs.k8s.io/docs/user/local-registry/)
- k3d: [config file](https://k3d.io/stable/usage/configfile/),
  [registries](https://k3d.io/stable/usage/registries/); k3s: [packaged components](https://docs.k3s.io/installation/packaged-components)
- [Gateway API](https://gateway-api.sigs.k8s.io/),
  [NGINX Gateway Fabric](https://docs.nginx.com/nginx-gateway-fabric/)
- [Skaffold file sync](https://skaffold.dev/docs/filesync/), [Tilt live update](https://docs.tilt.dev/live_update_tutorial.html)
- [NGINX upstream module: max_fails, fail_timeout](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#max_fails)
