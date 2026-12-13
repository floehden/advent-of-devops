# Day 14 – Networking Debugging

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-14>
> **Difficulty:** Advanced · **Topic:** Kubernetes

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Day 9 debugged a pod that didn't start. Today the pods start fine, are `Running` and `Ready`, and
still can't talk to each other. Networking failures are harder to see: nothing crashes, no event
is written, and a request only hangs or is refused. To find the cause, you follow a request on its
way and check each step:

```
frontend pod ──1──▶ CoreDNS ──2──▶ Service IP ──3──▶ backend pod ──4──▶ internet
   "backend"?      answers         kube-proxy        must listen on
                   10.96.x.x       picks a ready     the port and
                                   endpoint          be allowed in
```

Each arrow can break independently, and a broken early step hides the later ones. This stage is
prepared like the first days: the broken app runs in a local cluster, you debug and fix it, and
`verify.sh` checks the result.

## Today's Challenge

### Description

Your pods can't communicate with each other. DNS lookups are failing, services aren't reachable,
and you suspect network policies might be blocking traffic. Time to dive into Kubernetes
networking and debug the issues.

### Task

Debug and fix networking issues in a Kubernetes cluster.

### Requirements

- Diagnose DNS resolution problems
- Fix service connectivity issues
- Debug network policies
- Verify pod-to-pod communication
- Test external connectivity

### Targets

- [ ] DNS resolution working
- [ ] Services accessible from pods
- [ ] Network policies correctly configured
- [ ] Pod-to-pod communication functional
- [ ] External endpoints reachable

### Sample app (from the page)

[broken-app.yaml](broken-app.yaml), unchanged: namespace `broken-net`, a `frontend` (nginx:alpine,
port 80) and a `backend` ([hashicorp/http-echo](https://github.com/hashicorp/http-echo), answers
`backend` on port 5678), a `backend` Service, and a NetworkPolicy `deny-all`. The page's comments
already name one of the faults; there's more than one.

### Result and validation (from the page)

The page expects a `fixed-app.yaml` that creates the namespace **`fixed-net`**, then:

```bash
kubectl apply -f fixed-app.yaml
kubectl wait --for=condition=ready pod -l app=frontend -n fixed-net
kubectl wait --for=condition=ready pod -l app=backend -n fixed-net
kubectl get endpoints -n fixed-net          # backend and frontend both show pod IPs

FRONTEND_POD=$(kubectl get pod -n fixed-net -l app=frontend -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n fixed-net $FRONTEND_POD -- curl -s http://backend   # → backend
```

Its checklist:

```bash
kubectl get pods -n fixed-net                                                   # 1. all Running
kubectl get endpoints -n fixed-net                                              # 2. pod IPs
kubectl run dnstest --rm -it --image=busybox -n fixed-net -- nslookup backend   # 3. resolves
kubectl run curltest --rm -it --image=curlimages/curl -n fixed-net -- curl http://backend  # 4. responds
kubectl get networkpolicy -n fixed-net                                          # 5. policies listed
kubectl get pods -n kube-system -l k8s-app=kube-dns                             # 6. CoreDNS Running
```

And a test from a [netshoot](https://github.com/nicolaka/netshoot) pod: DNS by FQDN, the Service by
FQDN and short name, the backend's pod IP ("might fail due to network policy"), and
`curl -I https://google.com`.

### Best practices (from the page)

Do: use Services instead of pod IPs, test DNS first, label consistently (selectors must match
labels), use FQDNs across namespaces, document policies, monitor CoreDNS.
Don't: hardcode IPs, skip health checks, block DNS in policies, forget namespaces in service names,
mix up service and container ports.

---

## Key concepts

### How a Service finds its pods

A Service has no list of pods. It has a **selector**, and the control plane keeps
**EndpointSlices** with the IPs of all pods whose labels match it, and whether each one is ready.
kube-proxy turns that into rules on every node: a packet to the Service IP and port is rewritten
(DNAT) to one ready pod's IP and `targetPort`.

- A selector that matches nothing isn't an error. The Service exists, has an IP, resolves in DNS,
  and has no endpoints. A connection to it is refused right away.
- `kubectl get endpoints` still works but is deprecated since 1.33 (it prints a warning).
  `kubectl get endpointslices -l kubernetes.io/service-name=<svc>` is the current way.
- `port` is what clients connect to, `targetPort` is where the container listens. Only
  `targetPort` has to match the container.

### How DNS works in a pod

Every pod gets an `/etc/resolv.conf` from the kubelet:

```
search broken-net.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.96.0.10          # the kube-dns Service, in front of the CoreDNS pods
options ndots:5
```

- `backend` has fewer than 5 dots, so the resolver tries it with each `search` domain:
  `backend.broken-net.svc.cluster.local` first. That's why the short name works only inside the
  same namespace.
- With `ndots:5`, even `example.com` is first tried as `example.com.broken-net.svc.cluster.local`
  and so on: several lookups for one external name. A trailing dot (`example.com.`) skips that.
- DNS is a network request like any other: UDP port 53 (TCP 53 for large answers), from the pod to
  the CoreDNS pods in `kube-system`. Whatever can block traffic can block DNS.

### How NetworkPolicies work

- **Without any policy, everything is allowed.** As soon as a policy selects a pod for a direction
  (`policyTypes`), that pod is isolated in that direction, and only what some policy allows is
  allowed. Policies only add permissions; there's no "deny" rule and no order.
- **Both ends must agree.** A connection from A to B needs A's egress and B's ingress to allow it,
  if both are isolated.
- **Policies see pod IPs and container ports.** kube-proxy rewrites the Service address before
  the policy is checked, so a rule for the Service's `port` matches nothing if it differs from the
  `targetPort`.
- **Selectors:** `podSelector: {}` selects every pod in the policy's namespace. In `from`/`to`,
  a `namespaceSelector` and a `podSelector` **in the same list item** mean "these pods in these
  namespaces" (AND); as **two list items** they mean "these pods, or anything in these namespaces"
  (OR). One `-` makes the difference. Every namespace has the label
  `kubernetes.io/metadata.name: <name>`.
- **The CNI enforces them, not Kubernetes.** The API accepts NetworkPolicies on every cluster; if
  the network plugin doesn't implement them, they do nothing, silently. kind's kindnet enforces
  them (since kind 0.24), as do Calico and Cilium; flannel doesn't. Check this before trusting a
  test.

### Failures hide each other

A request fails at the first broken step. Fixing that step doesn't make it work; it moves the
failure to the next step, often with a different symptom (a timeout becomes "connection refused").
Fix one thing, test again, and note what changed.

---

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Cluster | any | kind, two nodes ([kind-config.yaml](kind-config.yaml)), Kubernetes 1.37 | NetworkPolicies are enforced; two nodes so traffic can cross nodes |
| Endpoints | `kubectl get endpoints` | `kubectl get endpointslices` too | the Endpoints API is deprecated since 1.33 |
| Verification | the checklist, by hand | [verify.sh](verify.sh): the five targets plus least privilege, scripted | repeatable, and it checks that the policies also *block* |

## Tools

| Tool | Version | For |
|---|---|---|
| kind | 0.34 | the cluster |
| kubectl | 1.37 | everything |
| nginx:alpine (the frontend) | – | has `curl`, `wget`, `nslookup`, `nc`: debug from inside it with `kubectl exec` |
| [nicolaka/netshoot](https://github.com/nicolaka/netshoot) | – | `dig`, `tcpdump`, `nc`, `curl`, `ss`, `iptables` … |
| `kubectl debug` | – | an ephemeral container *inside* an existing pod: same network namespace, same policies |

Two things worth knowing before you start:

- **http-echo has no shell.** `kubectl exec` into the backend won't work. To look from the
  backend's side, attach netshoot to it:
  `kubectl debug -n broken-net -it <backend-pod> --image=nicolaka/netshoot --target=backend`.
  The ephemeral container stays in the pod until the pod is replaced.
- **busybox `nslookup` exits with 1 on short names even when they resolve.** It tries every
  search domain and reports the NXDOMAIN of the others. Read the output, not the exit code, or use
  `getent hosts <name>` (the same resolver path as curl and most apps). The page's checklist point
  3 uses busybox `nslookup`.

## Getting started

```bash
cd day-14
kind create cluster --config kind-config.yaml     # context: kind-advent-day14
kubectl apply -f broken-app.yaml
kubectl config set-context --current --namespace=broken-net   # optional

NAMESPACE=broken-net ./verify.sh                  # the baseline: 10 checks fail
```

The cluster is already running with `broken-app.yaml` applied, so you can start debugging right
away. Delete it at the end with `kind delete cluster --name advent-day14`.

### Questions to guide you

Answer them in order; each one is about one step of the request's way.

1. Is DNS answering? Not just for `backend`: for an external name too?
2. Once DNS answers: does the Service have endpoints? If not, why not?
3. Once it has endpoints: which port does the traffic arrive on at the backend pod?
4. What exactly does each pod need to send and receive? Write it down before writing policies.
5. Should any pod in the namespace be able to call the backend? (The page's checklist point 4
   runs `curl` from a new pod. Decide whether that *should* work with your policies.)
6. The page's result shows endpoints for a `frontend` Service too. Is there one?

<details>
<summary>Hint 1: where to start</summary>

`kubectl exec` into the frontend, `cat /etc/resolv.conf`, then try `nslookup`, `curl` to the
Service name, `curl` to the backend's pod IP and port, and `curl` to an external site. Which of
them time out, and which fail fast?

</details>

<details>
<summary>Hint 2: one fault at a time</summary>

To see whether a symptom comes from the policy, compare with a copy of the app without it (another
namespace). Don't debug two faults at once.

</details>

<details>
<summary>Hint 3: the policy</summary>

Start from the page's `deny-all` and add policies, rather than removing it. List every connection
with source, destination and port: frontend → DNS, frontend → backend, frontend → internet,
anything else? Remember that DNS lives in another namespace.

</details>

## How to verify

```bash
./verify.sh                       # namespace fixed-net; NAMESPACE=... for another one
```

It checks from inside the frontend pod, and from two test pods: one in the namespace with labels
no policy allows, and one in a temporary namespace of its own (a client of the app).

| Target | Checks |
|---|---|
| (pods) | both Deployments available |
| DNS resolution working | CoreDNS ready; `backend`, its FQDN and an external name resolve |
| Services accessible from pods | `backend` and `frontend` have ready endpoints; `http://backend` and the FQDN answer `backend`; the frontend Service answers from another namespace (endpoints alone don't prove the `targetPort`) |
| Pod-to-pod communication | the backend's pod IP on 5678 answers |
| External endpoints reachable | `https://example.com` (`EXTERNAL_URL=...` to change it) |
| Network policies correctly configured | at least one policy; a default deny for ingress; neither test pod can reach the backend (Service or pod IP). INFO: whether egress is denied by default too |

Plus the page's validation commands and checklist above, by hand.

---

## My solution

### Files

| File | Content |
|---|---|
| [fixed-app.yaml](fixed-app.yaml) | the fix: namespace `fixed-net`, both apps with two replicas, named ports and readiness probes, both Services, four NetworkPolicies |
| [verify.sh](verify.sh) | the five targets plus least privilege, from inside the frontend and from two test pods |
| [broken-app.yaml](broken-app.yaml), [kind-config.yaml](kind-config.yaml) | the page's sample, the cluster |
| [../.github/workflows/day-14-networking.yml](../.github/workflows/day-14-networking.yml) | CI: kubeconform `-strict` and shellcheck; on a kind cluster the broken app must fail `verify.sh`, the fix must pass, the fix without `allow-dns` must fail |

### Debugging log

On `broken-net`, then on the attempts in `fixed-net`:

| # | Command and output | What it told me |
|---|---|---|
| 1 | in the frontend: `cat /etc/resolv.conf` → `nameserver 10.96.0.10`, `search broken-net.svc.cluster.local …` | the pod's DNS setup is normal |
| 2 | `nslookup backend` → `connection timed out; no servers could be reached` | not "name not found": DNS packets get no answer at all |
| 3 | `kubectl get pods -n kube-system -l k8s-app=kube-dns` → 2/2 Running | CoreDNS is fine, so something in between drops the packets |
| 4 | `curl <backend-pod-ip>:5678` and `curl https://1.1.1.1` → both time out (exit 28) | not a DNS problem: **all** outgoing traffic is dropped. `deny-all` selects every pod for Ingress and Egress and allows nothing |
| 5 | without `deny-all` (deleted for a test, then applied again): `nslookup backend` → `10.96.32.46`; `curl http://backend` → `Could not connect … after 115 ms` | DNS works; the Service has an IP but refuses fast, so nothing is behind it. The second fault was hidden by the first |
| 6 | `kubectl get endpointslices` → `ENDPOINTS <unset>`; Service selector `app=api`, pod labels `app=backend` | the selector matches no pod |
| 7 | first fix: selector corrected, `deny-all` replaced by one ingress policy on the backend → `verify.sh`: 3 failures | traffic works, but no frontend Service (2 checks), and no default deny: everything except "who reaches the backend" was open |
| 8 | second fix: `kubectl get netpol -A` → `default  default-deny-ingress`, `fixed-net  allow-frontend-to-backend  POD-SELECTOR app=frontend` | the deny had no `namespace:` and landed in `default`; `matchLabels` had `app:` twice, the last one won, so the policy protected the frontend instead of the backend |
| 9 | same version: `curl http://frontend` → `Could not connect … after 119 ms`, although the Service has endpoints; EndpointSlice port `5679` | `targetPort: 5679`, nginx listens on 80. `verify.sh` didn't check this yet (it does now) |

### Root causes

| # | Fault in `broken-app.yaml` | Symptom | Fix |
|---|---|---|---|
| 1 | `deny-all` isolates every pod in both directions and nothing allows anything back | DNS times out, every connection times out, including the internet | keep the deny, add policies for exactly the connections the app needs (table below) |
| 2 | backend Service selects `app: api` | Service resolves but has no endpoints: connection refused within ~100 ms | `app: backend` |
| 3 | no `frontend` Service (the page's result lists its endpoints) | – | added |

### Fix

[fixed-app.yaml](fixed-app.yaml). The policies, one row per connection:

| From | To | Port | Policy |
|---|---|---|---|
| everything | nothing | – | `default-deny`: `podSelector: {}`, Ingress and Egress, no rules (the page's `deny-all`, kept) |
| every pod | CoreDNS pods in `kube-system` | UDP and TCP 53 | `allow-dns`: `namespaceSelector` (`kubernetes.io/metadata.name`) **and** `podSelector` (`k8s-app: kube-dns`) in one list item |
| anyone | frontend | TCP 80 | `frontend` ingress: it's the entry point |
| frontend | backend | TCP 5678 | `frontend` egress **and** `backend` ingress: both ends must allow it |
| frontend | internet | TCP 443 | `frontend` egress: `0.0.0.0/0` except the private ranges, so not the rest of the cluster |

Besides the policies:

- **Named ports** (`name: http`, `targetPort: http`): the Service follows the container port, so the
  mismatch from row 9 of the log can't happen.
- **Readiness probes**: only ready pods become endpoints. http-echo has `/health`.
- **Two replicas** each, as in the page's expected output; images pinned by tag and digest.

### Verification

```
$ ./verify.sh
Namespace fixed-net, context kind-advent-day14
0. Pods are running and ready
  PASS deployment frontend is available
  PASS deployment backend is available
1. DNS resolution working
  PASS CoreDNS pods are ready
  PASS frontend resolves the short name: backend
  PASS frontend resolves the FQDN: backend.fixed-net.svc.cluster.local
  PASS frontend resolves an external name: kubernetes.io
2. Services accessible from pods
  PASS service backend has ready endpoints: 10.244.1.25 10.244.1.26
  PASS service frontend has ready endpoints: 10.244.1.23 10.244.1.24
  PASS frontend -> http://backend answers "backend"
  PASS frontend -> http://backend.fixed-net.svc.cluster.local answers "backend"
  PASS a pod in another namespace -> http://frontend.fixed-net.svc.cluster.local answers (nginx)
3. Pod-to-pod communication functional
  PASS frontend -> backend pod 10.244.1.25:5678 directly
4. External endpoints reachable
  PASS frontend -> https://example.com
5. Network policies correctly configured
  PASS NetworkPolicies in the namespace: 4
  PASS a default deny for ingress (podSelector {}, no ingress rules)
  PASS a pod in fixed-net with other labels can't reach http://backend
  PASS a pod in fixed-net with other labels can't reach the backend pod 10.244.1.25:5678
  PASS a pod in another namespace can't reach the backend Service
  PASS a pod in another namespace can't reach the backend pod 10.244.1.25:5678
  INFO a pod in fixed-net with other labels can't reach https://example.com: egress is denied by default

All checks passed.
```

The same script on the other versions:

| Version | Failed checks |
|---|---|
| `broken-app.yaml` | 10: DNS (3), endpoints (2), Services (3), pod-to-pod, internet |
| first attempt (selector fixed, one backend ingress policy, no deny) | 3: no frontend Service (endpoints, answer), no default deny |
| second attempt (deny in `default`, duplicate `app:`, `targetPort: 5679`) | 6: frontend doesn't answer, no default deny, the backend is reachable from both test pods (Service and pod IP) |
| the page's reference solution | 8: DNS (3), Service (2), pod-to-pod, internet, no default deny (see the comparison) |
| a variant of mine without any policy | 6: every policy check |
| a variant of mine without `allow-dns` | 6: DNS (3), Service (2), internet |

The page's validation commands against `fixed-net`:

| Command | Result |
|---|---|
| `kubectl wait …`, `kubectl get endpoints` | ✅ two pod IPs for each Service (plus the deprecation warning) |
| `kubectl exec $FRONTEND_POD -- curl -s http://backend` | ✅ `backend` |
| checklist 1, 2, 5, 6 | ✅ |
| checklist 3: `kubectl run dnstest --image=busybox -- nslookup backend` | resolves `backend.fixed-net.svc.cluster.local`, but the pod ends `Failed`: busybox exits 1 because of the NXDOMAIN of the other search domains |
| checklist 4: `kubectl run curltest … curl http://backend` | ❌ times out, **on purpose**: only the frontend may call the backend |
| netshoot: DNS by FQDN | ✅ |
| netshoot: `curl` to the backend by FQDN, short name, pod IP | ❌ times out, on purpose (the page expects a failure only for the pod IP) |
| netshoot: `curl -I https://google.com` | ❌ times out, on purpose: egress is denied by default; only the frontend may go out ("unless egress policy blocks", the page says) |

Checklist 4 contradicts "Network policies correctly configured": if any new pod can call the backend,
the policy protects nothing. I chose least privilege. The page's own reference fails that check too
(its backend policy also only allows the frontend).

### What the tools found

- **A dropped packet and a refused connection look different.** Measured here:

  | Cause | `curl` |
  |---|---|
  | NetworkPolicy drops the packet | times out (exit 28), after `-m` seconds |
  | Service without endpoints | `Could not connect` after ~115 ms (exit 7) |
  | Service with a wrong `targetPort` | `Could not connect` after ~119 ms (exit 7) |

  A timeout points at policies (or routing); a fast refusal points at the Service or the app.
- **kubectl accepts a duplicate key without a word.** `matchLabels` with `app:` twice applied fine,
  also with `--dry-run=server`: YAML keeps the last value. `kubeconform -strict` rejects it:
  `key "app" already set in map`.
- **A NetworkPolicy without `namespace:` goes to the current namespace** (`default` here), where it
  protects nothing in `fixed-net` and nobody notices. The same applies to every namespaced resource.
- **busybox `nslookup` exits 1 for short names that resolve** (see [Tools](#tools)). It made one of
  my own checks fail against a correct fix; `verify.sh` uses `getent hosts` now.
- **`kubectl port-forward` ignores NetworkPolicies.** `port-forward svc/backend` answered `backend`
  although only the frontend may reach it: the connection starts inside the pod's network
  namespace. The page's Service debugging uses it, which is fine for testing the Service, but it
  can't test a policy.
- **`kubectl get endpoints` is deprecated** (warning since 1.33); EndpointSlices also show whether
  each endpoint is ready.
- **My own checks had two gaps:**
  - "the frontend Service has endpoints" passed with `targetPort: 5679`. Endpoints don't prove the
    port. It now has to answer.
  - The first version of that check ran from a test pod inside `fixed-net`, which the default
    egress deny blocks completely. An entry point is tested from outside: the pod now runs in a
    temporary namespace of its own.
- **One external check failed once** (`https://example.com` from the frontend) and passed on every
  run after; a network glitch, not the policy. A single failure of an internet check isn't proof,
  so that check retries twice now.

### Comparison with the reference solution

The page's solution has a debugging toolkit (netshoot, DNS, Service, policy and pod-to-pod
commands) and a `fixed-app.yaml`. I applied the YAML unchanged, in the namespace `ref-net`, and
ran `verify.sh` and the page's own commands against it.

**It doesn't work: 8 checks fail**, including the page's own expected result:

```
$ kubectl exec -n ref-net $FRONTEND_POD -- curl -s http://backend
command terminated with exit code 28
```

Two faults in its `allow-dns` policy:

1. **The DNS rule selects nothing.** `namespaceSelector: {matchLabels: {name: kube-system}}`, but
   `kube-system` has no `name` label, only `kubernetes.io/metadata.name: kube-system`, which
   Kubernetes sets on every namespace. The reference adds `name: fixed-net` to its own namespace,
   probably assuming all namespaces have it. Result: DNS is blocked for every pod.
2. **`allow-dns` isolates every pod for egress.** It selects `podSelector: {}` with `policyTypes:
   [Egress]`, so from then on every pod may only send what some policy allows: DNS, and nothing
   else. No policy allows frontend → backend or anything to the internet. With fault 1 fixed
   (patched on the cluster), DNS works, and 5 checks still fail: the frontend can't reach the
   backend, by name or IP, or the internet.

That's the page's own best practice ("Don't block DNS") turned around: the policy meant to allow
DNS is what blocks everything else. It only works on a cluster whose CNI doesn't enforce
NetworkPolicies, where it looks correct because nothing is enforced.

Other differences:

| | Reference | Mine |
|---|---|---|
| Default deny | none: pods no policy selects (a new pod in the namespace) are open for ingress | `default-deny`, Ingress and Egress, as the page's `deny-all` |
| DNS | UDP 53 only, to any pod in the (unmatched) namespace | UDP and TCP 53 (TCP for large answers), only to the CoreDNS pods |
| Frontend → backend | not allowed (egress), so it fails | allowed on both sides, port 5678 |
| Internet | not allowed | frontend only, 443, private ranges excluded |
| Backend ingress | from the frontend, port 5678 | same |
| Frontend ingress | port 80 from anywhere | same |
| Named ports | on containers and Services, but `targetPort` still a number | `targetPort: http` |
| Readiness probes | none | both |
| Images | `nginx:alpine`, `http-echo` without a tag | pinned by tag and digest |

Smaller things in the toolkit:

- "Test connectivity without policy: `kubectl label namespace broken-net network-policy-test=true`"
  does nothing: no policy refers to that label. Testing without the policy means a copy without it
  (a second namespace) or deleting it.
- Its `netdebug` pod runs in `broken-net`, so `deny-all` applies to it: every test from it times
  out, whatever the cause. That's useful to know, not a bug, but it can't separate the two faults.
  `kubectl debug` with netshoot in a pod, or a copy of the namespace without the policy, can.
- "Port mismatch → Connection refused" is right (measured above), and so are the explanations of
  Services, DNS names and the flat pod network.

### Learnings

- **Networking is debugged along the path:** resolv.conf → DNS → Service IP → endpoints → pod
  port → policy on both ends. Test each step on its own (`getent hosts`, curl to the Service, curl
  to the pod IP, curl to the internet) and the failing step names itself.
- **Timeout = something drops it; fast refusal = nothing listens.** That one distinction split the
  page's two faults.
- **NetworkPolicies are allow-lists that add up.** Nothing overrides anything; a default deny plus
  allows is the whole model. Both ends must allow a connection, and the port is the pod's, not the
  Service's.
- **A policy for one thing changes everything else.** `podSelector: {}` with `policyTypes: [Egress]`
  makes every pod egress-isolated, even if the policy's only rule is "allow DNS". The reference
  shows what happens.
- **Selectors fail silently.** A Service selector that matches nothing, a `namespaceSelector` on a
  label that doesn't exist, a duplicate key, a missing `namespace:` — none of them gives an error.
  Check what a selector selects (`kubectl get pods -l …`, `kubectl get netpol` and its
  POD-SELECTOR, EndpointSlices), and validate with `kubeconform -strict`.
- **Test that a policy blocks, not only that the app works.** Both of my attempts' faults and the
  reference's open namespace only showed up in "X must *not* reach Y" checks.
- **A test needs the right vantage point.** A test pod is subject to policies too; a pod in the
  namespace can't test an entry point under a default egress deny, and `port-forward` can't test a
  policy at all.

---

## Resources

- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/)
- [Kubernetes: Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/)
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/)
- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/)
- [Kubernetes: Ephemeral containers and `kubectl debug`](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/#ephemeral-container)
- [NetworkPolicy editor (Cilium)](https://editor.networkpolicy.io/): draws what a policy allows
- [kind: kindnet and NetworkPolicies (release 0.24)](https://github.com/kubernetes-sigs/kind/releases/tag/v0.24.0)
- [nicolaka/netshoot](https://github.com/nicolaka/netshoot)
