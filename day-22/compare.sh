#!/usr/bin/env bash
# Measures kind and k3d side by side on this machine: one cluster at a time, each built from
# scratch with the same shape (1 control plane + 2 workers), the same Gateway and the same app.
# Node images are pulled before timing starts, so the times don't include downloads.
#
#   ./compare.sh            # about 6 minutes; writes results/compare-<os>-<arch>.md
#
# Deletes both Day 22 clusters first and leaves none running at the end.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
# shellcheck source=env.sh
. ./env.sh
./tools.sh >/dev/null

NAME=advent-day22
IDLE=${IDLE:-60} # seconds to let the cluster settle before measuring memory and CPU
OUT=results/compare-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m).md
mkdir -p results

now() { perl -MTime::HiRes=time -e 'printf "%.1f\n", time'; }
since() { perl -e "printf '%.1f', $(now) - $1"; }
img() { sed -n "s/^ *image: *//p" "$1" | head -1; }

ctx() { echo "$1-$NAME"; }
label() { case $1 in kind) echo "io.x-k8s.kind.cluster=$NAME" ;; k3d) echo "k3d.cluster=$NAME" ;; esac; }
containers() { docker ps -q --filter "label=$(label "$1")"; }

# Sum of memory over the cluster's containers, in MiB, from docker stats.
mem_mib() {
  # shellcheck disable=SC2046
  docker stats --no-stream --format '{{.MemUsage}}' $(containers "$1") | awk '
    { split($1, a, /[A-Za-z]+/); v = a[1]; u = $1; gsub(/[0-9.]/, "", u)
      if (u == "GiB") v *= 1024; else if (u == "KiB") v /= 1024; else if (u == "B") v /= 1048576
      s += v }
    END { printf "%.0f", s }'
}
# Average CPU over 5 samples, in percent of one core.
cpu_pct() {
  local _
  for _ in 1 2 3 4 5; do
    # shellcheck disable=SC2046
    docker stats --no-stream --format '{{.CPUPerc}}' $(containers "$1") | tr -d '%' | awk '{s += $1} END {print s}'
  done | awk '{s += $1} END {printf "%.0f", s / NR}'
}

# One entry per workload outside the app's namespaces: Deployments without the ReplicaSet hash,
# DaemonSets and Jobs by name, static pods (owned by the Node) without the node suffix.
workloads() {
  python3 -I -c '
import json, re, sys
names = set()
for p in json.load(sys.stdin)["items"]:
    ns, pod = p["metadata"]["namespace"], p["metadata"]["name"]
    if ns in ("dev", "gateway", "nginx-gateway"):
        continue
    owner = (p["metadata"].get("ownerReferences") or [{}])[0]
    kind, name = owner.get("kind"), owner.get("name", pod)
    if kind == "ReplicaSet":
        name = re.sub("-[a-z0-9]{8,10}$", "", name)
    elif kind == "Node":
        name = pod[: -len(name) - 1] if pod.endswith("-" + name) else pod
    names.add(ns + "/" + name)
print(" ".join(sorted(names)))
'
}

# Results as R_<cluster>_<key>; no associative arrays, so it runs on macOS bash 3.2 too.
set_r() { printf -v "R_$1_$2" '%s' "$3"; }
r() { local v="R_$1_$2"; echo "${!v}"; }
measure() { # kind|k3d
  local c=$1 k t0 image
  k=$(ctx "$c")
  echo "=== $c"
  ./setup.sh "$c" down >/dev/null 2>&1
  case $c in kind) image=$(img kind-config.yaml) ;; k3d) image=$(img k3d-config.yaml) ;; esac
  docker pull -q "$image" >/dev/null
  set_r "$c" image "$(docker image inspect "$image" --format '{{.Size}}' | awk '{printf "%.0f", $1 / 1048576}')"

  local prev
  prev=$(kubectl config current-context 2>/dev/null || true)
  t0=$(now)
  case $c in
    kind) kind create cluster --config kind-config.yaml >/dev/null 2>&1 ;;
    k3d) k3d cluster create --config k3d-config.yaml >/dev/null 2>&1 ;;
  esac
  set_r "$c" create "$(since "$t0")"
  [ -n "$prev" ] && kubectl config use-context "$prev" >/dev/null 2>&1
  kubectl --context "$k" wait --for=condition=Ready nodes --all --timeout=300s >/dev/null
  set_r "$c" ready "$(since "$t0")"

  ./setup.sh "$c" >/dev/null 2>&1 # registry, CRDs, NGINX Gateway Fabric, Gateway
  set_r "$c" gateway "$(since "$t0")"
  skaffold run --kube-context "$k" >/dev/null 2>&1
  set_r "$c" app "$(since "$t0")"

  set_r "$c" containers "$(containers "$c" | wc -l | tr -d ' ')"
  set_r "$c" pods "$(kubectl --context "$k" get pods -A --no-headers | wc -l | tr -d ' ')"
  set_r "$c" system "$(kubectl --context "$k" get pods -A -o json | workloads)"
  set_r "$c" storage "$(kubectl --context "$k" get storageclass -o jsonpath='{range .items[*]}{.metadata.name} ({.provisioner}){" "}{end}')"

  echo "letting it settle for ${IDLE}s"
  sleep "$IDLE"
  set_r "$c" top no
  kubectl --context "$k" top nodes >/dev/null 2>&1 && set_r "$c" top yes
  set_r "$c" mem "$(mem_mib "$c")"
  set_r "$c" cpu "$(cpu_pct "$c")"

  t0=$(now)
  ./setup.sh "$c" down >/dev/null 2>&1
  set_r "$c" delete "$(since "$t0")"
}

measure kind
measure k3d
docker rm -f day22-registry >/dev/null 2>&1

{
  echo "# kind vs k3d on $(uname -sm), $(date -u +%F)"
  echo
  echo "Docker: $(docker info --format '{{.OperatingSystem}}, {{.NCPU}} CPUs, {{.MemTotal}}' | awk -F', ' '{printf "%s, %s, %.1f GiB", $1, $2, $3 / 1073741824}')."
  echo "Both clusters: 1 control plane + 2 workers, NGINX Gateway Fabric, the hello app with 2 replicas."
  echo "Node images were pulled before timing. Memory and CPU after ${IDLE}s idle, from docker stats."
  echo
  echo "| | kind $(kind version | awk '{print $2}') | k3d $(k3d version | awk 'NR==1{print $3}') |"
  echo "|---|---|---|"
  echo "| Kubernetes | $(img kind-config.yaml | sed -E 's/.*:(v[0-9.]+)@.*/\1/') | $(img k3d-config.yaml | sed -E 's/.*:(v[0-9.]+-k3s[0-9]+)@.*/\1/') |"
  echo "| node image | $(r kind image) MiB | $(r k3d image) MiB |"
  echo "| create command returns | $(r kind create) s | $(r k3d create) s |"
  echo "| all nodes Ready | $(r kind ready) s | $(r k3d ready) s |"
  echo "| + Gateway API, NGF, Gateway Programmed | $(r kind gateway) s | $(r k3d gateway) s |"
  echo "| + app deployed (skaffold run) | $(r kind app) s | $(r k3d app) s |"
  echo "| Docker containers | $(r kind containers) | $(r k3d containers) |"
  echo "| pods in all namespaces | $(r kind pods) | $(r k3d pods) |"
  echo "| memory, all containers | $(r kind mem) MiB | $(r k3d mem) MiB |"
  echo "| CPU at idle (100 = 1 core) | $(r kind cpu) % | $(r k3d cpu) % |"
  # shellcheck disable=SC2016 # the backticks are Markdown
  echo '| `kubectl top` works (after the idle time) |'" $(r kind top) | $(r k3d top) |"
  echo "| StorageClass | $(r kind storage) | $(r k3d storage) |"
  echo "| delete | $(r kind delete) s | $(r k3d delete) s |"
  echo
  echo "System pods (everything outside dev, gateway, nginx-gateway):"
  echo
  echo "- kind: $(r kind system)"
  echo "- k3d: $(r k3d system)"
} >"$OUT"
cat "$OUT"
