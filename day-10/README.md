# Day 10 – Wrap the App in a Helm Chart

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-10>
> **Difficulty:** Advanced · **Topic:** Kubernetes

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

On Day 8 the app ran in one environment from plain manifests. A second and third environment
would mean copies of every file that differ in a few lines (replicas, host names, resources) and
drift apart over time. **Helm** turns the manifests into templates and moves the differences into
values files:

```text
templates/   +   values.yaml   +   values-prod.yaml   +   --set ...   ──▶   manifests for prod
(one copy)       (defaults)        (what differs)          (one-off)
```

On top of that, Helm tracks every install and upgrade as a numbered **release revision**, which
makes `helm rollback` possible.

The chart deploys the Day 8 app (image built from [`../day-08/app`](../day-08/app/)), so everything
from Day 8 (probes, graceful shutdown, Pod Security) carries over, now configurable per environment.

## Today's Challenge

### Scenario

You've been applying Kubernetes YAML files manually for each environment (dev, staging, prod),
copying and modifying values each time. Helm charts package everything together, with templating
for customization.

### Task

Create a Helm chart for your application.

### Requirements

- [x] Package deployment, service and configmap as a chart
- [x] Use templating for environment-specific values
- [x] Support multiple environments via values files
- [x] Include proper chart metadata
- [x] Test chart deployment

### Targets

- [x] Working Helm chart structure
- [x] Templated resources
- [x] Values files for dev/staging/prod
- [x] Chart validates successfully
- [x] Deploys to a Kubernetes cluster

### Expected structure (from the page)

`Chart.yaml`, `values.yaml`, `values-dev/staging/prod.yaml`, `templates/` with deployment, service,
configmap, ingress, hpa, `_helpers.tpl` and `NOTES.txt`, an empty `charts/` and a `.helmignore`.

### Result and validation (from the page)

`helm lint`, a dry run, install to `demo-dev` with the dev values, `helm upgrade` after appending
`replicaCount: 3` to `values-dev.yaml`, `helm history`, `helm rollback`. The checklist renders with
`helm template`, validates with `kubectl apply --dry-run=client`, installs a `test-release`,
upgrades it with `--set replicaCount=2`, checks the replicas and uninstalls.

### Best practices (from the page)

| Do | Don't |
|---|---|
| Use helpers: keep templates DRY | Hardcode: use values for everything |
| Version charts (SemVer) | Skip linting |
| Sensible defaults in `values.yaml` | Ignore `NOTES.txt` |
| Document all values | Forget `.helmignore` |
| Test: lint, template, deploy | Make charts too complex |
| Checksum annotations: restart pods on config changes | |

## Key concepts

### Chart, release, revision

| Term | What it is | Here |
|---|---|---|
| **Chart** | a package of templates + default values + metadata, versioned with SemVer | `demo-app` 0.1.0 |
| **appVersion** | the version of the *app* the chart deploys by default | 1.0.0 (the image tag) |
| **Release** | one installation of a chart, with a name, in a namespace | `demo-app` in `demo-dev`, `demo-staging`, `demo-prod` |
| **Revision** | every install, upgrade and rollback of a release, numbered | `helm history`, stored as Secrets in the namespace |

Chart version and app version change independently. A new template (say, a PDB) bumps the
chart version, a new image bumps `appVersion`.

### Where a value comes from

Lowest to highest precedence: `values.yaml` in the chart → each `-f file` in order → each
`--set`. Then `values.schema.json` validates the **merged** result before anything is rendered.

The trap: `helm upgrade` doesn't remember the `-f` files of the last revision. An upgrade with
only `--set replicaCount=2` starts again from the chart defaults. That's exactly what the page's
checklist does, see "Results".

### Helpers, checksums, and who owns `replicas`

- **`_helpers.tpl`** defines named templates (`define` / `include`) for names and labels, so every
  resource gets the same selector labels, which can never change after the first install.
- **`checksum/config`**: environment variables from a ConfigMap are read once at container start
  (Day 8). The Deployment's pod template carries a hash of the rendered ConfigMap. A config change
  changes the hash, which changes the pod template, which rolls the pods. A replica change doesn't.
- **HPA vs. `replicas`**: with autoscaling, the Deployment template leaves `replicas` out entirely.
  Otherwise every `helm upgrade` would reset the HPA's choice to the chart's number.

### Helm 4

Helm 4 (November 2025) changed a few things the page (written for Helm 3) relies on:

| Page | Helm 4 |
|---|---|
| `helm install --dry-run --debug` | bare `--dry-run` is deprecated (`--dry-run=client` or `=server`); `--debug` now dumps the whole values schema into the log. `helm template` is the cleaner way to look at manifests |
| `helm install` returns after the pods are up? | it never did by default, and still doesn't: the default wait strategy is `hookOnly`. `--wait` waits for readiness (strategy `watcher`) |
| `--atomic` | renamed to `--rollback-on-failure` |
| client-side apply | server-side apply is the default for new releases |

## Where our setup differs from the page

| Topic | Page | Here | Why |
|---|---|---|---|
| Image | `your-registry/demo-app` | `demo-app:1.0.0` built from Day 8, loaded into kind | no registry needed |
| Environments | one release per install command | three namespaces in one kind cluster, `helm upgrade --install` | idempotent: the same command installs or upgrades |
| Namespaces | `--create-namespace` | created by `verify.sh` with Pod Security `restricted` enforced | `--create-namespace` creates a plain namespace; the chart's pods should be proven to meet `restricted` |
| Validation | `helm lint`, `kubectl apply --dry-run=client` | `helm lint --strict`, a values schema, kubeconform per environment, `helm test`, scripted upgrade/rollback | `kubectl apply --dry-run=client` needs a cluster (it downloads the OpenAPI schema: without one, `failed to download openapi`); kubeconform validates offline, in CI's static job |
| `charts/` | empty directory | not present | no dependencies, and Git doesn't track empty directories |
| Ingress controller | `nginx` | ingresses are rendered and created, but no controller is installed | the cluster has none; staging and prod hosts are example.com names anyway |

## Tools

| Tool | Version | Install |
|---|---|---|
| Helm | 4.3.3 (upgraded from 3.19.0) | `brew install helm` |
| yq | 4.54.3 (new) | `brew install yq` |
| kind, kubectl, kubeconform, Trivy, shellcheck | as on Days 8–9 | |
| metrics-server | v0.9.1, in the cluster | for the prod HPA |

CI: `azure/setup-helm` v5.1.0 (Helm pinned to 4.3.3; the runner image ships 4.3.2),
`helm/kind-action` v1.15.2, `aquasecurity/trivy-action` v0.36.0, all pinned to commit SHAs.

## How to verify

From `day-10/`:

```bash
# Without a cluster: lint, schema, rendered output per environment, rejected values (30 checks)
./test-chart.sh

# See what an environment gets
helm template demo-app demo-app/ -f demo-app/values-prod.yaml

# Cluster
kind create cluster --config kind-config.yaml
kubectl wait --for=condition=Ready nodes --all --timeout=120s
docker build -t demo-app:1.0.0 ../day-08/app
kind load docker-image demo-app:1.0.0 --name advent-day10
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.9.1/components.yaml
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'

# Deploy dev, staging and prod, check each, then upgrade/rollback on dev (about 50 s)
./verify.sh

# One environment by hand
helm upgrade --install demo-app demo-app/ -f demo-app/values-dev.yaml -n demo-dev --create-namespace --wait
helm test demo-app -n demo-dev
helm history demo-app -n demo-dev

kind delete cluster --name advent-day10
```

## My solution

### Files

```text
day-10/
├── demo-app/                      # the chart
│   ├── Chart.yaml                 # version 0.1.0, appVersion 1.0.0, kubeVersion >= 1.34
│   ├── values.yaml                # documented defaults
│   ├── values.schema.json         # validates every value, rejects unknown keys
│   ├── values-dev.yaml            # 1 replica, no preStop wait, no spreading
│   ├── values-staging.yaml        # 2 replicas, PDB, Ingress
│   ├── values-prod.yaml           # HPA 3-10, PDB, Ingress with TLS, more resources
│   ├── .helmignore
│   └── templates/
│       ├── _helpers.tpl           # name, fullname, labels, selector labels, version, image
│       ├── configmap.yaml         # APP_NAME, VERSION
│       ├── deployment.yaml        # checksum/config, probes, preStop, security context
│       ├── service.yaml
│       ├── ingress.yaml           # if ingress.enabled
│       ├── hpa.yaml               # if autoscaling.enabled; fails on min > max
│       ├── pdb.yaml               # if enabled and more than one replica
│       ├── NOTES.txt              # how to reach the app, per Service type/Ingress
│       └── tests/test-connection.yaml   # helm test: GET /ready through the Service
├── test-chart.sh                  # static tests, no cluster
├── verify.sh                      # deploy all environments, upgrade, rollback
└── kind-config.yaml
```

CI: [`.github/workflows/day-10-helm-chart.yml`](../.github/workflows/day-10-helm-chart.yml). It has
a `chart` job (test-chart.sh, Trivy on the chart with the prod values, shellcheck, `helm package`)
and a `deploy` job (kind, metrics-server, the Day 8 image, verify.sh). It also runs when
`day-08/app` changes, because that's the image the chart deploys.

### What differs per environment

| | dev | staging | prod |
|---|---|---|---|
| Replicas | 1 | 2 | HPA, 3–10 at 70 % CPU |
| `APP_NAME` | Advent Demo App (dev) | Advent Demo App (staging) | Advent Demo App |
| preStop wait | 0 s (one pod, nobody to fail over to) | 5 s | 5 s |
| Topology spread | off | on | on |
| PodDisruptionBudget | – | `maxUnavailable: 1` | `maxUnavailable: 1` |
| Ingress | – | demo-staging.example.com | demo.example.com with TLS |
| Resources | 50m / 64 Mi, limits 500m / 128 Mi | same | 100m / 96 Mi, limits 1 CPU / 192 Mi |

Each environment file contains only these differences: 11 to 30 lines, against 260 lines of rendered
manifests for prod.

### Design decisions

- **`VERSION` comes from the image tag.** The ConfigMap's `VERSION` is `image.tag`, or the chart's
  `appVersion`. On Day 8 it was a second, hand-maintained copy of the version. Now the version the
  app reports is the version that runs.
- **A values schema with `additionalProperties: false`.** A typo like `replicacount: 3` would
  otherwise be silently ignored: Helm merges unknown keys and no template reads them. The schema
  also rejects `image.tag: latest`, unknown Service types, ports below 1024 (the pod runs as
  non-root), and an enabled Ingress without hosts.
- **`fail` in a template for rules a schema can't express.** `autoscaling.minReplicas` greater than
  `maxReplicas` stops rendering with a clear message.
- **No PDB for a single replica**, even if enabled: `maxUnavailable: 1` on one pod allows evicting
  it anyway, and `minAvailable: 1` would block node drains forever.
- **`helm test` instead of a hand-written curl.** The test pod is part of the chart, so every
  consumer gets it: `helm test demo-app -n demo-prod`. It meets Pod Security `restricted` like
  the app.
- **No ServiceAccount, no `imagePullSecrets`, no `env` list.** The app doesn't call the Kubernetes
  API (`automountServiceAccountToken: false`), the image comes from no registry, and the app reads
  three variables. The page's own advice: don't make charts too complex.
- **Environment files inside the chart directory**, as the page shows. They end up in the package
  (`helm package` includes them), which is harmless but unusual: in practice they usually live with
  the deployment config (a GitOps repo), not with the chart.

### Results

`./test-chart.sh` (30 checks, no cluster, 2.4 s):

```text
Lint and schema validation, per environment
  PASS values-prod.yaml: helm lint --strict
  PASS values-prod.yaml: rendered manifests valid for Kubernetes 1.37.0 (kubeconform -strict)
  ...
Environment differences
  PASS prod: Deployment has no replicas field (the HPA owns it)
  PASS prod: HPA 3-10 pods at 70 % CPU
  ...
Templating
  PASS VERSION in the ConfigMap follows image.tag
  PASS checksum/config changes when the config changes
  PASS checksum/config stays the same when only replicas change
  PASS release name containing the chart name isn't repeated (demo-app-dev, not demo-app-dev-demo-app)
  ...
Values that must be rejected
  PASS replicaCount=0: at '/replicaCount': minimum: got 0, want 1
  PASS replicaCount as a string: at '/replicaCount': got string, want integer
  PASS image.tag=latest: at '/image/tag': 'not' failed
  PASS unknown service type: at '/service/type': value must be one of 'ClusterIP', 'NodePort', 'LoadBalancer'
  PASS typo in a key (replicacount): at '': additional properties 'replicacount' not allowed
  PASS ingress enabled without hosts: at '/ingress/hosts': minItems: got 0, want 1
  PASS autoscaling min > max: execution error at (demo-app/templates/hpa.yaml:3:4): autoscaling.minReplicas (5) is greater than ...
  PASS privileged port: at '/containerPort': minimum: got 80, want 1,024
```

`./verify.sh` against kind (about 50 s; passed twice in a row, so it's idempotent):

```text
== Each environment gets its own values
  PASS dev: 1 of 1 pods ready
  PASS dev: GET / answers "Advent Demo App (dev) 1.0.0"
  PASS staging: 2 of 2 pods ready
  PASS staging: GET / answers "Advent Demo App (staging) 1.0.0"
  PASS prod: 3 of 3 pods ready
  PASS prod: GET / answers "Advent Demo App 1.0.0"
  PASS prod: replicas come from the HPA (3-10), not from the Deployment
  PASS staging: Ingress for demo-staging.example.com, PodDisruptionBudget
  PASS dev: neither Ingress nor PodDisruptionBudget nor HPA
  (plus helm test per environment)
== Upgrade and rollback (dev)
  PASS upgrade to 3 replicas: revision 3, 3 pods ready
  PASS replica change only: the existing pod kept running (no config change, same checksum)
  PASS rollback: revision 4 is revision 2 again, 1 pod ready
       REVISION  STATUS      DESCRIPTION
       2         superseded  Upgrade complete
       3         superseded  Upgrade complete
       4         deployed    Rollback to 2
== The page's 'helm upgrade --set replicaCount=2' without -f (dev)
  PASS the dev values are gone: GET / answers "Advent Demo App 1.0.0", not "Advent Demo App (dev)"
  PASS helm get values: only replicaCount is left
  PASS APP_NAME changed, so checksum/config changed and all pods were replaced
  PASS back to the dev values: "Advent Demo App (dev) 1.0.0", 1 pod
```

The page's checklist step 4 (`helm upgrade test-release demo-app/ --set replicaCount=2`) passes its
own check ("replicas should be 2") and silently throws away the dev values file: `APP_NAME`
falls back to the default, and every pod is replaced because the config checksum changed.
`helm get values` shows what the release actually got. Ways out: always pass the same `-f` files,
`--reuse-values` (keeps the last values, but also ignores new chart defaults), or
`--reset-then-reuse-values`.

**CI** ([run 48309519284](https://github.com/floehden/advent-of-devops/actions/runs/48309519284)):
green on the first push; `chart` 12 s, `deploy` 2 min 44 s. On the runner (Helm 4.3.3, kubeconform
0.8.0, shellcheck 0.11.0) test-chart.sh passes all 30 checks, Trivy finds nothing HIGH or
CRITICAL, and verify.sh deploys all three environments and passes every check, including the
upgrade, the rollback and the lost dev values.

Experiments:

| Experiment | Result |
|---|---|
| The page's `echo "replicaCount: 3" >> values-dev.yaml` when the file already has `replicaCount` | duplicate key, silently accepted: the last one wins (3 replicas), `helm lint` passes. Works by accident here; a duplicated key by mistake goes unnoticed the same way |
| Prod release **before** metrics-server was installed | the HPA still raised the Deployment to 3 (`Current number of replicas below Spec.MinReplicas`) but reported `ScalingActive False: failed to get cpu utilization`: it holds the minimum and can't scale up. `helm install --wait` returned after 8 s, while the Deployment still had its default of 1 replica |
| After installing metrics-server | `cpu: 2%/70%`, 3 replicas |
| `helm install --dry-run --debug` (the page) | `--dry-run is deprecated and should be replaced with '--dry-run=client'`, plus the full values schema as a debug log line |
| `helm package` | 6.6 KB archive with the templates, schema and all values files |

### What the tools found

- **Trivy:** no HIGH or CRITICAL findings, with the default or the prod values. Three LOW, the same
  as on Day 8: UID/GID not above 10000 (the image's user is 1000), and "namespace not set" (Helm
  sets the namespace at install time).
- **yq printed blank lines for documents it should have skipped.** `select(.kind == "X") | [...] | join("-")`
  produced one empty line per non-matching document of the `helm template` output, and an empty input
  produces `null`. `test-chart.sh` filters with one yq call and evaluates with a second.
- **macOS bash 3.2** treats an empty array as unbound under `set -u`; the script avoids empty
  arrays instead of using the usual `${arr[@]+...}` workaround.
- **shellcheck 0.9.0** reported SC2016 for a `bash -c '…'` (like on Day 9), now a function. The
  scripts pass with shellcheck 0.9.0, 0.11.0 (CI) and 0.12.0.

### Comparison with the reference solution

The reference chart is close to what `helm create` generates, plus a ConfigMap and three values files.

| | Reference | Mine |
|---|---|---|
| Chart version | 1.0.0 | 0.1.0 (first version, the interface can still change) |
| `kubeVersion` | – | `>=1.34.0-0` (the preStop sleep action) |
| Values validation | none | `values.schema.json`, unknown keys rejected, `fail` for min > max |
| Tests | manual checklist | `helm test` hook in the chart, `test-chart.sh` (30 static checks), `verify.sh`, CI |
| ConfigMap | `APP_NAME`, `LOG_LEVEL`, `NODE_ENV` | `APP_NAME`, `VERSION` (from the image tag); the app reads nothing else |
| ServiceAccount | `serviceAccount.create: true`, used by the Deployment, **no template creates it** | none, token not mounted |
| dev image | tag `dev-latest`, `pullPolicy: Always` | the release's version; `latest` rejected by the schema |
| prod replicas | `replicaCount: 5` **and** autoscaling enabled | autoscaling only; the Deployment has no `replicas` field |
| HPA metrics | CPU 70 % and memory 80 % (inherited from the defaults) | CPU 70 % |
| PodDisruptionBudget | – | staging and prod |
| staging values | listed in the tree, no content given | 2 replicas, PDB, Ingress |
| Checksum annotation, helpers, `replicas` omitted with HPA | ✅ | ✅ the same patterns |

Three things in the reference don't work as written:

- **The missing ServiceAccount.** With `create: true`, the Deployment references a ServiceAccount
  named like the release, but there's no `serviceaccount.yaml`. I tested what that does: the
  ReplicaSet can't create a single pod (`error looking up service account sa-test/demo-app:
  serviceaccount "demo-app" not found`). And since Helm doesn't wait for pods by default, the
  page's `helm install` still reports `STATUS: deployed`.
- **`replicaCount: 5` in prod does nothing.** Autoscaling is enabled in the same file, so the
  template leaves `replicas` out. The number suggests a decision that never takes effect.
- **`dev-latest` with `pullPolicy: Always`** contradicts the page's own "don't use latest": dev
  gets whatever was pushed last, and a rollback doesn't roll back the image.

The reference does get the core patterns right: helpers with stable selector labels, the checksum
annotation, and leaving `replicas` out when an HPA is active.

### Learnings

- **A chart is an interface.** `values.yaml` is its documentation, `values.schema.json` its type
  checker. Without the schema, a typo in a key is silently ignored.
- **`helm upgrade` doesn't remember your `-f` files.** The page's own checklist demonstrates it:
  its check passes while the dev values are gone. `helm get values` shows what a release really got.
- **Test the rendered output, not only the templates.** `helm lint` passed with a duplicated key and
  would pass with a dead `replicaCount` next to an HPA. Assertions on `helm template` output catch
  what the chart actually produces per environment.
- **"deployed" doesn't mean running.** Helm 4 doesn't wait for pods unless asked (`--wait`), and
  even then `--wait` returned before the HPA had scaled. `helm test` checks what users experience.
- **The checksum annotation decides when pods restart.** Config change: all pods replaced. Replica
  change: the existing pod keeps running. Both verified.
- **A major tool upgrade changes the docs underneath you.** Half of the page's Helm commands print
  deprecation warnings or behave differently under Helm 4.

## Resources

- [Helm docs](https://helm.sh/docs/) · [Chart best practices](https://helm.sh/docs/chart_best_practices/)
- [Charts: `values.schema.json`](https://helm.sh/docs/topics/charts/#schema-files) ·
  [Chart tests](https://helm.sh/docs/topics/chart_tests/)
- [Automatically roll deployments (checksum annotation)](https://helm.sh/docs/howto/charts_tips_and_tricks/#automatically-roll-deployments)
- [HorizontalPodAutoscaler](https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/)
