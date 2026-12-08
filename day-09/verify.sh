#!/usr/bin/env bash
# The page's "Complete Debugging Checklist" (7 points), automated, for the fixed deployment.
#
#   ./verify.sh
#   KUBE_CONTEXT=my-cluster ./verify.sh
set -euo pipefail

KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day09}"
NAMESPACE=broken-app
SELECTOR=app=fixed-app
REPLICAS=2

k() { kubectl --context "$KUBE_CONTEXT" -n "$NAMESPACE" "$@"; }
pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
pods() { k get pods -l "$SELECTOR" -o jsonpath="$1"; }
indent() { sed 's/^/       /'; }
no_error_lines() { ! grep -qE '\[(error|emerg|crit)\]' <<<"$1"; }

k rollout status deployment/fixed-app --timeout=120s >/dev/null

echo "1. Pod is running"
phases=$(pods '{range .items[*]}{.status.phase}{"\n"}{end}' | sort | uniq -c | xargs)
check "phases: $phases" test "$phases" = "$REPLICAS Running"

echo "2. No restarts"
restarts=$(pods '{range .items[*]}{.status.containerStatuses[0].restartCount}{"\n"}{end}' | paste -sd+ - | bc)
check "restarts in total: $restarts" test "$restarts" = 0

echo "3. All containers ready"
ready=$(pods '{range .items[*]}{range .status.containerStatuses[*]}{.ready}{"\n"}{end}{end}' | grep -c true || true)
check "$ready of $REPLICAS containers ready" test "$ready" = "$REPLICAS"

echo "4. No warning events for the fixed pods"
names=$(pods '{range .items[*]}{.metadata.name}{"|"}{end}')
warnings=$(k get events --field-selector type=Warning -o jsonpath='{range .items[*]}{.involvedObject.name} {.reason}: {.message}{"\n"}{end}' \
  | grep -E "^(${names%|}|fixed-app) " || true)
[[ -z "$warnings" ]] || indent <<<"$warnings"
check "warning events: $(grep -c . <<<"$warnings" || true)" test -z "$warnings"

echo "5. Logs show a normal startup"
pod=$(pods '{.items[0].metadata.name}')
# The whole log, not --tail: nginx writes an access log line for every probe request (about 18 per
# minute), so after a few minutes the startup lines are no longer among the last ones.
logs=$(k logs "$pod")
check "$pod: nginx started its worker process(es)" grep -q "start worker process" <<<"$logs"
check "$pod: no [error] or [emerg] lines" no_error_lines "$logs"

echo "6. Probes configured and passing"
probes=$(pods '{.items[0].spec.containers[0].readinessProbe.httpGet.port} {.items[0].spec.containers[0].livenessProbe.httpGet.port} {.items[0].spec.containers[0].ports[0].name}')
read -r rport lport pname <<<"$probes"
check "readiness and liveness probe the container port \"$pname\"" test "$rport/$lport" = "$pname/$pname"
unhealthy=$(k get events --field-selector reason=Unhealthy -o jsonpath='{range .items[*]}{.involvedObject.name}{"\n"}{end}' \
  | grep -cE "^(${names%|})$" || true)
check "failed probes: $unhealthy" test "$unhealthy" = 0

echo "7. Application responds through the Service"
# A short-lived curl pod. Not `kubectl run --rm -i`: for a command that finishes in milliseconds the
# attach can miss its output (seen in CI). Run it, wait until it has finished, then read its logs.
# The security context meets Pod Security "restricted", so the namespace doesn't warn about it.
tester="verify-curl-$RANDOM"
k apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $tester
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 100 # curl_user in the image
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: curl
      image: curlimages/curl:8.17.0
      args: ["curl", "-fsS", "-m", "5", "http://fixed-app.broken-app.svc.cluster.local"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities:
          drop: ["ALL"]
EOF
deadline=$((SECONDS + 90)) # includes pulling the curl image
until phase=$(k get pod "$tester" -o jsonpath='{.status.phase}') && [[ "$phase" == Succeeded || "$phase" == Failed ]]; do
  ((SECONDS < deadline)) || break
  sleep 1
done
body=$(k logs "$tester" 2>&1 || true)
k delete pod "$tester" --wait=false >/dev/null
title=$(grep -o '<title>[^<]*</title>' <<<"$body" || true)
shown=${title:-${body:0:200}}
check "in-cluster request: pod $phase, $shown" test "$title" = "<title>Welcome to nginx!</title>"

if usage=$(k top pod -l "$SELECTOR" --no-headers 2>/dev/null) && [[ -n "$usage" ]]; then
  echo "Resource usage (kubectl top):"
  indent <<<"$usage"
fi

printf '\nAll checks passed.\n'
