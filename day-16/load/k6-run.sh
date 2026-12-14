#!/usr/bin/env bash
# Runs load/k6.js in the cluster as a pod and waits for it.
#
#   load/k6-run.sh NAMESPACE NAME TARGET RATE DURATION [--background]
#   load/k6-run.sh autoscale-demo k6-rps http://metrics-app/ 50 3m
#   NO_REUSE=1 load/k6-run.sh ...   # a new connection per request
#
# Prints k6's summary (requests, failures, latency) when it ends. With --background it starts the
# pod and returns; `kubectl logs` the pod later.
set -euo pipefail
ns=$1 name=$2 target=$3 rate=$4 duration=$5 mode=${6:-}
ctx=${KUBE_CONTEXT:-kind-advent-day16}
dir=$(cd "$(dirname "$0")" && pwd)
k() { kubectl --context "$ctx" -n "$ns" "$@"; }

k create configmap k6-script --from-file="$dir/k6.js" --dry-run=client -o yaml | k apply -f - >/dev/null
k delete pod "$name" --ignore-not-found --now >/dev/null
k apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $name
  labels: {app: k6}
spec:
  restartPolicy: Never
  containers:
    - name: k6
      image: grafana/k6:2.4.0@sha256:d41bb79cd8de5a7ad619b53570e3712633e8bff0937010a5c6c57a4747e7a276
      args: ["run", "--quiet", "--no-color", "/scripts/k6.js"]
      env:
        - {name: TARGET, value: "$target"}
        - {name: RATE, value: "$rate"}
        - {name: DURATION, value: "$duration"}
        - {name: MAX_VUS, value: "${MAX_VUS:-400}"}
        - {name: NO_REUSE, value: "${NO_REUSE:-0}"}
      volumeMounts: [{name: script, mountPath: /scripts}]
  volumes: [{name: script, configMap: {name: k6-script}}]
YAML
[ "$mode" = --background ] && exit 0
k wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$name" --timeout=30m >/dev/null 2>&1 || true
k logs "$name" | grep -E 'http_req_failed|http_reqs|http_req_duration|dropped_iterations' || true
