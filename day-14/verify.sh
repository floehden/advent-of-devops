#!/usr/bin/env bash
# Checks the page's five targets (plus least privilege) against a namespace in the cluster.
#
#   ./verify.sh                          # fixed-net, the page's namespace for the fixed app
#   NAMESPACE=broken-net ./verify.sh     # the broken baseline: most checks fail
#   KUBE_CONTEXT=my-cluster ./verify.sh
#
# Runs every check, even after a failure, and exits 1 if any failed.
# Tests from the frontend run inside the frontend pod (nginx:alpine has curl and nslookup), so the
# frontend's own NetworkPolicies apply to them. The "other pod" is a short-lived pod with labels
# that no policy should allow.
set -uo pipefail

KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day14}"
NAMESPACE="${NAMESPACE:-fixed-net}"
EXTERNAL_URL="${EXTERNAL_URL:-https://example.com}"
OTHER_IMAGE="${OTHER_IMAGE:-nginx:alpine}" # already on the nodes; has curl and nslookup

k() { kubectl --context "$KUBE_CONTEXT" -n "$NAMESPACE" "$@"; }
failures=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; failures=$((failures + 1)); }
check() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
info() { printf '  \033[33mINFO\033[0m %s\n' "$*"; }
check_not() { local what=$1; shift; if "$@" >/dev/null 2>&1; then fail "$what"; else pass "$what"; fi; }

pod_of() { k get pod -l "app=$1" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
ip_of() { k get pod -l "app=$1" --field-selector=status.phase=Running -o jsonpath='{.items[0].status.podIP}' 2>/dev/null; }
in_pod() { local pod=$1; shift; k exec "$pod" -- "$@"; }
in_pod_ns() { local ns=$1 pod=$2; shift 2; kubectl --context "$KUBE_CONTEXT" -n "$ns" exec "$pod" -- "$@"; }
# curl: body must contain "backend" (http-echo's answer)
says_backend() { local pod=$1 url=$2 ns=${3:-$NAMESPACE}; grep -q backend <<<"$(in_pod_ns "$ns" "$pod" curl -sS -m 5 "$url")"; }
# getent, not nslookup: busybox nslookup tries every search domain and exits 1 if any of them is
# NXDOMAIN, even when the name resolved. getent uses the C library resolver, like curl and the app.
says_nginx() { local pod=$1 url=$2 ns=${3:-$NAMESPACE}; grep -q "Welcome to nginx" <<<"$(in_pod_ns "$ns" "$pod" curl -sS -m 5 "$url")"; }
resolves() { in_pod "$1" timeout 8 getent hosts "$2"; }
# Ready addresses of a Service, from its EndpointSlices (the Endpoints API is deprecated)
ready_endpoints() {
  k get endpointslices -l "kubernetes.io/service-name=$1" \
    -o jsonpath='{range .items[*].endpoints[?(@.conditions.ready==true)]}{.addresses[0]}{" "}{end}' 2>/dev/null
}
has_endpoints() { [ -n "$(ready_endpoints "$1")" ]; }

echo "Namespace $NAMESPACE, context $KUBE_CONTEXT"
if ! kubectl --context "$KUBE_CONTEXT" get namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo "Namespace $NAMESPACE doesn't exist. Apply your fixed manifest first." >&2
  exit 2
fi

echo "0. Pods are running and ready"
for app in frontend backend; do
  check "deployment $app is available" k rollout status "deployment/$app" --timeout=90s
done
FE=$(pod_of frontend)
BE_IP=$(ip_of backend)
[ -n "$FE" ] || { echo "No running frontend pod: the remaining checks need one." >&2; exit 1; }

echo "1. DNS resolution working"
check "CoreDNS pods are ready" kubectl --context "$KUBE_CONTEXT" -n kube-system wait --for=condition=ready pod -l k8s-app=kube-dns --timeout=30s
check "frontend resolves the short name: backend" resolves "$FE" backend
check "frontend resolves the FQDN: backend.$NAMESPACE.svc.cluster.local" resolves "$FE" "backend.$NAMESPACE.svc.cluster.local"
check "frontend resolves an external name: kubernetes.io" resolves "$FE" kubernetes.io

# Two test pods, started once: one in the namespace with labels no policy should allow, and one in
# a namespace of its own, like a client of the app (an ingress controller, another team's service).
# Not `kubectl run --rm -i`: attach can miss the output of a short command. Start, wait, exec, delete.
OUTSIDE_NS=verify-outside-$$
cleanup() {
  k delete pod "verify-inside-$$" --now --ignore-not-found >/dev/null 2>&1
  kubectl --context "$KUBE_CONTEXT" delete namespace "$OUTSIDE_NS" --wait=false --ignore-not-found >/dev/null 2>&1
}
trap cleanup EXIT
start_pod() { # namespace name label
  kubectl --context "$KUBE_CONTEXT" -n "$1" run "$2" --image="$OTHER_IMAGE" --labels="$3" --restart=Never \
    --command -- sleep 300 >/dev/null 2>&1 \
    && kubectl --context "$KUBE_CONTEXT" -n "$1" wait --for=condition=ready "pod/$2" --timeout=60s >/dev/null 2>&1 \
    && echo "$2"
}
inside=$(start_pod "$NAMESPACE" "verify-inside-$$" app=verify-other) || fail "couldn't start a test pod in $NAMESPACE"
kubectl --context "$KUBE_CONTEXT" create namespace "$OUTSIDE_NS" >/dev/null 2>&1
outside=$(start_pod "$OUTSIDE_NS" "verify-outside" app=verify-outside) || fail "couldn't start a test pod in $OUTSIDE_NS"

echo "2. Services accessible from pods"
eps=$(ready_endpoints backend)
check "service backend has ready endpoints: ${eps:-none}" has_endpoints backend
eps=$(ready_endpoints frontend)
check "service frontend has ready endpoints: ${eps:-none}" has_endpoints frontend
check "frontend -> http://backend answers \"backend\"" says_backend "$FE" http://backend
check "frontend -> http://backend.$NAMESPACE.svc.cluster.local answers \"backend\"" says_backend "$FE" "http://backend.$NAMESPACE.svc.cluster.local"
# Endpoints alone don't prove that the Service's targetPort is right: the entry point must answer.
[ -n "$outside" ] && check "a pod in another namespace -> http://frontend.$NAMESPACE.svc.cluster.local answers (nginx)" \
  says_nginx "$outside" "http://frontend.$NAMESPACE.svc.cluster.local" "$OUTSIDE_NS"

echo "3. Pod-to-pod communication functional"
check "frontend -> backend pod ${BE_IP:-?}:5678 directly" says_backend "$FE" "http://${BE_IP:-0.0.0.0}:5678"

echo "4. External endpoints reachable"
# Two retries: one failure of an internet request isn't proof (seen once while testing).
check "frontend -> $EXTERNAL_URL" in_pod "$FE" curl -sS -o /dev/null -m 10 --retry 2 --retry-all-errors "$EXTERNAL_URL"

echo "5. Network policies correctly configured"
policies=$(k get networkpolicy -o name 2>/dev/null | wc -l | tr -d ' ')
check "NetworkPolicies in the namespace: $policies" test "$policies" -gt 0
default_deny=$(k get networkpolicy -o json 2>/dev/null | jq -r '[.items[] | select((.spec.podSelector | length) == 0
  and (.spec.ingress // [] | length) == 0 and (.spec.policyTypes | index("Ingress")))] | length')
check "a default deny for ingress (podSelector {}, no ingress rules)" test "${default_deny:-0}" -gt 0
if [ -n "$inside" ]; then
  check_not "a pod in $NAMESPACE with other labels can't reach http://backend" says_backend "$inside" http://backend
  check_not "a pod in $NAMESPACE with other labels can't reach the backend pod ${BE_IP:-?}:5678" says_backend "$inside" "http://${BE_IP:-0.0.0.0}:5678"
fi
if [ -n "$outside" ]; then
  check_not "a pod in another namespace can't reach the backend Service" says_backend "$outside" "http://backend.$NAMESPACE.svc.cluster.local" "$OUTSIDE_NS"
  check_not "a pod in another namespace can't reach the backend pod ${BE_IP:-?}:5678" says_backend "$outside" "http://${BE_IP:-0.0.0.0}:5678" "$OUTSIDE_NS"
fi
# Not required by the page's targets: is egress denied by default too?
if [ -n "$inside" ]; then
  if in_pod "$inside" curl -sS -o /dev/null -m 5 "$EXTERNAL_URL" >/dev/null 2>&1; then
    info "a pod in $NAMESPACE with other labels can reach $EXTERNAL_URL: egress isn't denied by default"
  else
    info "a pod in $NAMESPACE with other labels can't reach $EXTERNAL_URL: egress is denied by default"
  fi
fi

echo
if [ "$failures" -eq 0 ]; then
  printf '\033[32mAll checks passed.\033[0m\n'
else
  printf '\033[31m%d check(s) failed.\033[0m\n' "$failures"
  exit 1
fi
