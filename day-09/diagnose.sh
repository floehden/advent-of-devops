#!/usr/bin/env bash
# First-look triage for a namespace: the commands from the debugging process in one go.
# Read-only: changes nothing in the cluster.
#
#   ./diagnose.sh                  # namespace broken-app
#   ./diagnose.sh my-namespace
#   KUBE_CONTEXT=my-cluster ./diagnose.sh my-namespace
set -euo pipefail

NAMESPACE="${1:-broken-app}"
KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day09}"
k() { kubectl --context "$KUBE_CONTEXT" -n "$NAMESPACE" "$@"; }
section() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

section "Pods"
k get pods -o wide

section "Warning events, oldest first"
k get events --field-selector type=Warning --sort-by=.lastTimestamp \
  -o custom-columns='LAST:.lastTimestamp,COUNT:.count,OBJECT:.involvedObject.name,REASON:.reason,MESSAGE:.message' 2>/dev/null \
  | cut -c1-220

# For every pod that isn't fully ready: why, per container.
for pod in $(k get pods -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'); do
  ready=$(k get pod "$pod" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')
  [[ "$ready" == "True" ]] && continue
  section "Pod $pod (not ready)"
  node=$(k get pod "$pod" -o jsonpath='{.spec.nodeName}')
  if [[ -z "$node" ]]; then
    # Not scheduled: no node, no image pull, no logs. Only the scheduler's message helps.
    echo "  not scheduled: $(k get pod "$pod" -o jsonpath='{.status.conditions[?(@.type=="PodScheduled")].message}')"
    echo "  requests: $(k get pod "$pod" -o jsonpath='{range .spec.containers[*]}{.name}={.resources.requests}{" "}{end}')"
    continue
  fi
  k get pod "$pod" -o json | jq -r '
    .status.containerStatuses[]? |
    "  container \(.name): restarts \(.restartCount)",
    (.state | to_entries[] | "    now:  \(.key) \(.value.reason // "") \(.value.message // "" | .[0:200])"),
    (.lastState | to_entries[]? | "    last: \(.key) \(.value.reason // "") exit code \(.value.exitCode // "-")")'
  # Logs of the previous container: the crash is in there, not in the current (restarted) one.
  if [[ "$(k get pod "$pod" -o jsonpath='{.status.containerStatuses[0].restartCount}')" != "0" ]]; then
    echo "  logs --previous (last 5 lines):"
    k logs "$pod" --previous --all-containers --tail=5 2>&1 | sed 's/^/    /'
  fi
done

section "Services and their endpoints"
# A Service whose targetPort nothing listens on still has endpoints: compare with the pods' ports.
for svc in $(k get svc -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'); do
  echo "  $svc: targetPort $(k get svc "$svc" -o jsonpath='{.spec.ports[*].targetPort}')," \
    "endpoints: $(k get endpointslices -l "kubernetes.io/service-name=$svc" -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]}{"("}{.conditions.ready}{") "}{end}')"
done
echo "  container ports: $(k get pods -o jsonpath='{range .items[*]}{.metadata.name}={.spec.containers[*].ports[*].containerPort}{" "}{end}')"
