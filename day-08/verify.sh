#!/usr/bin/env bash
# Verifies the Day 8 deployment: the checks from the page's "Validation" section, automated,
# plus self-healing, Pod Security and a rolling update under load.
#
#   ./verify.sh                      # against the kind cluster from kind-config.yaml
#   KUBE_CONTEXT=minikube BASE_URL=$(minikube service demo-app -n demo-app --url) ./verify.sh
#
# Changes the cluster on purpose (restarts, deletes and scales pods) and leaves the Deployment
# as the manifests describe it. Exits non-zero if a check fails.
set -euo pipefail

KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day08}"
NAMESPACE="${NAMESPACE:-demo-app}"
BASE_URL="${BASE_URL:-http://localhost:8080}"
SELECTOR="app.kubernetes.io/name=demo-app"
REPLICAS=3
cd "$(dirname "$0")"

k() { kubectl --context "$KUBE_CONTEXT" -n "$NAMESPACE" "$@"; }
pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
step() { printf '\n== %s\n' "$*"; }
# check "<what>" <command...>: PASS if the command succeeds, FAIL (and stop) otherwise
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
indent() { sed "s/^/       ${1:-}/"; }
# Waits until the Deployment has finished rolling out and every pod of the old ReplicaSets is gone.
settle() {
  k rollout status deployment/demo-app --timeout=120s >/dev/null
  k wait --for=delete pod -l "$SELECTOR" --field-selector=status.phase!=Running --timeout=60s >/dev/null 2>&1 || true
  local deadline=$((SECONDS + 60))
  while [[ "$(k get pods -l "$SELECTOR" --no-headers | wc -l | tr -d ' ')" != "$(k get deployment demo-app -o jsonpath='{.spec.replicas}')" ]]; do
    ((SECONDS < deadline)) || fail "old pods are still terminating after 60 s"
    sleep 1
  done
}
ready_pods() { k get pods -l "$SELECTOR" -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' | grep -c True || true; }

step "Deployment"
settle
ready=$(ready_pods)
check "$ready of $REPLICAS replicas ready" test "$ready" = "$REPLICAS"
nodes=$(k get pods -l "$SELECTOR" -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | wc -l | tr -d ' ')
pass "pods run on $nodes node(s)"

step "Service routes traffic to the pods"
body=$(curl -fsS --max-time 5 "$BASE_URL/")
check "GET / answers with APP_NAME from the ConfigMap: $(jq -r .app <<<"$body")" test "$(jq -r .app <<<"$body")" = "Advent Demo App"
status=$(curl -fsS --max-time 5 "$BASE_URL/health" | jq -r .status)
check "GET /health: $status" test "$status" = healthy
status=$(curl -fsS --max-time 5 "$BASE_URL/ready" | jq -r .status)
check "GET /ready: $status" test "$status" = ready

step "Load balancing"
# Every curl opens a new connection, and kube-proxy picks a pod per connection.
# (kubectl port-forward wouldn't show this: it always tunnels to a single pod.)
# Ready pods are not instantly reachable: kube-proxy on each node programs new endpoints shortly
# after the EndpointSlice changes. Right after a rollout, all requests can still go to the first
# pod that became ready (seen in CI), so retry for up to 15 s.
start=$SECONDS
while :; do
  hosts=$(for _ in $(seq 30); do curl -fsS --max-time 5 "$BASE_URL/" | jq -r .hostname; done | sort | uniq -c)
  distinct=$(wc -l <<<"$hosts" | tr -d ' ')
  [[ "$distinct" == "$REPLICAS" ]] || ((SECONDS - start >= 15)) && break
  sleep 1
done
indent <<<"$hosts"
check "30 requests reached $distinct of $REPLICAS pods (after $((SECONDS - start)) s)" test "$distinct" = "$REPLICAS"

step "Readiness probe keeps traffic away during startup"
# The app answers /ready with 503 for its first 5 seconds. The pod's Ready condition must turn
# true only after that, so the Service doesn't send requests to a pod that isn't warmed up.
pod=$(k get pods -l "$SELECTOR" -o jsonpath='{.items[0].metadata.name}')
started=$(k get pod "$pod" -o jsonpath='{.status.containerStatuses[0].state.running.startedAt}')
ready_at=$(k get pod "$pod" -o jsonpath='{.status.conditions[?(@.type=="Ready")].lastTransitionTime}')
to_epoch() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s; }
delay=$(($(to_epoch "$ready_at") - $(to_epoch "$started")))
check "$pod became ready ${delay} s after its container started (app warm-up: 5 s)" test "$delay" -ge 5

step "Liveness probe restarts an unhealthy container"
pod=$(k get pods -l "$SELECTOR" -o jsonpath='{.items[0].metadata.name}')
restarts=$(k get pod "$pod" -o jsonpath='{.status.containerStatuses[0].restartCount}')
# node:alpine has BusyBox wget, not curl
k exec "$pod" -- wget -qO- --post-data='' http://localhost:3000/health/toggle >/dev/null
# BusyBox wget exits non-zero on a 503
if k exec "$pod" -- wget -q -O /dev/null http://localhost:3000/health 2>/dev/null; then
  fail "/health toggle had no effect on $pod"
fi
pass "$pod now answers /health with 503"
start=$SECONDS
until (($(k get pod "$pod" -o jsonpath='{.status.containerStatuses[0].restartCount}') > restarts)); do
  ((SECONDS - start < 60)) || fail "$pod wasn't restarted within 60 s"
  sleep 1
done
pass "kubelet restarted the container after $((SECONDS - start)) s (restart count $restarts -> $((restarts + 1)))"
events=$(k get events --field-selector "involvedObject.name=$pod,reason=Unhealthy" -o jsonpath='{range .items[*]}{.message}{"\n"}{end}')
grep -m1 Liveness <<<"$events" | indent "event: " || true
k wait --for=condition=Ready "pod/$pod" --timeout=60s >/dev/null
check "the restarted container is healthy again (the flag was only in memory)" \
  k exec "$pod" -- wget -q -O /dev/null http://localhost:3000/health

step "Self-healing: a deleted pod is replaced"
pod=$(k get pods -l "$SELECTOR" -o jsonpath='{.items[0].metadata.name}')
k delete pod "$pod" --wait=false >/dev/null
start=$SECONDS
settle
check "$pod deleted, $(ready_pods) of $REPLICAS ready again after $((SECONDS - start)) s" test "$(ready_pods)" = "$REPLICAS"

step "Scaling"
k scale deployment demo-app --replicas=5 >/dev/null
settle
check "scaled up: $(ready_pods) of 5 ready" test "$(ready_pods)" = 5
k scale deployment demo-app --replicas=2 >/dev/null
settle
check "scaled down: $(ready_pods) of 2 ready" test "$(ready_pods)" = 2
# Back to what the manifests say. `kubectl scale` changes only the live object; the next
# `kubectl apply` would reset it anyway.
kubectl --context "$KUBE_CONTEXT" apply -k k8s/ >/dev/null
settle
check "kubectl apply -k restored the manifest's replicas: $(ready_pods) of $REPLICAS ready" test "$(ready_pods)" = "$REPLICAS"

step "Pod Security: the namespace rejects pods that run as root"
if out=$(k run root-test --image=demo-app:1.0.0 --restart=Never --dry-run=server \
  --overrides='{"spec":{"securityContext":{"runAsUser":0}}}' 2>&1); then
  fail "a root pod was accepted: $out"
else
  pass "rejected: $(grep -o 'violates PodSecurity "restricted:[^"]*"' <<<"$out")"
fi

step "Rolling update without failed requests"
codes=$(mktemp)
trap 'rm -f "$codes"' EXIT
(while [[ ! -e "$codes.stop" ]]; do
  curl -s -o /dev/null -w '%{http_code}\n' --max-time 2 "$BASE_URL/" >>"$codes" || true
  sleep 0.05
done) &
loader=$!
start=$SECONDS
k rollout restart deployment/demo-app >/dev/null
settle
sleep 2
touch "$codes.stop"
wait "$loader"
rm -f "$codes.stop"
total=$(wc -l <"$codes" | tr -d ' ')
failed=$(grep -vc '^200$' "$codes" || true)
((failed == 0)) || sort "$codes" | uniq -c | indent
check "$total requests during a $((SECONDS - start)) s rollout, $failed failed" test "$failed" = 0

printf '\nAll checks passed.\n'
