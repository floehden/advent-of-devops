#!/usr/bin/env bash
# Checks the Day 16 targets on the cluster that setup.sh builds.
#
#   ./verify.sh            # static checks, then load, scale-up and scale-down (about 12 minutes)
#   ./verify.sh --static   # only the checks that need no load (seconds)
#
# Load: k6 sends a fixed request rate to web-app (CPU HPA) and to metrics-app (custom metric HPA)
# at the same time. Both must scale above their minimum, no request may fail, and both must come
# back to the minimum after the stabilization window.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

CTX=${KUBE_CONTEXT:-kind-advent-day16}
NS=autoscale-demo
CPU_RATE=${CPU_RATE:-3000}         # req/s to web-app; about 75% CPU on 2 nginx pods
RPS_RATE=${RPS_RATE:-50}           # req/s to metrics-app; 25 per pod against a target of 10
LOAD_FOR=${LOAD_FOR:-2m}
UP_TIMEOUT=${UP_TIMEOUT:-180}      # seconds until both have scaled up
DOWN_TIMEOUT=${DOWN_TIMEOUT:-720}  # seconds until both are back at minReplicas
k() { kubectl --context "$CTX" "$@"; }

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok()  { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

replicas() { k -n "$NS" get deploy "$1" -o jsonpath='{.status.replicas}'; }
min_of()   { k -n "$NS" get hpa "$1" -o jsonpath='{.spec.minReplicas}'; }

# --- static checks ------------------------------------------------------------------------------
apiservice_available() {
  [ "$(k get apiservice "$1" -o jsonpath='{.status.conditions[?(@.type=="Available")].status}')" = True ]
}
top_works() { grep -q . <<<"$(k -n "$NS" top pods --no-headers)"; }
custom_metric_listed() {
  grep -q '"pods/http_requests_per_second"' <<<"$(k get --raw /apis/custom.metrics.k8s.io/v1beta1)"
}
custom_metric_has_values() {
  grep -q '"value"' <<<"$(k get --raw "/apis/custom.metrics.k8s.io/v1beta1/namespaces/$NS/pods/*/http_requests_per_second")"
}
# Every metric of the HPA has a current value (no <unknown>), and the HPA can compute a scale.
hpa_has_metrics() {
  local want got active
  want=$(k -n "$NS" get hpa "$1" -o jsonpath='{range .spec.metrics[*]}{.type}{"\n"}{end}' | wc -l)
  got=$(k -n "$NS" get hpa "$1" -o jsonpath='{range .status.currentMetrics[*]}{.type}{"\n"}{end}' | grep -c .)
  active=$(k -n "$NS" get hpa "$1" -o jsonpath='{.status.conditions[?(@.type=="ScalingActive")].status}')
  [ "$want" -gt 0 ] && [ "$got" -eq "$want" ] && [ "$active" = True ]
}
# Utilization targets are a percentage of the request: a container without one breaks the HPA.
# Reads the running pods, not the Deployment: a container with a limit but no request gets the
# limit as its request, and that is what the HPA divides by.
# Prints "cpu/memory" per container; every line must have both values.
all_set() {
  local lines
  lines=$(k -n "$NS" get pods -l "app=$1" -o jsonpath="{range .items[*].spec.containers[*]}{.resources.$2.cpu}/{.resources.$2.memory}{\"\\n\"}{end}") || return 1
  [ -n "$lines" ] && ! grep -qE '^/|/$' <<<"$lines"
}
has_requests() { all_set "$1" requests; }
has_limits() { all_set "$1" limits; }
at_min() { [ "$(replicas "$1")" = "$(min_of "$2")" ]; }

echo "== Static checks"
check "metrics-server: v1beta1.metrics.k8s.io is Available" apiservice_available v1beta1.metrics.k8s.io
check "kubectl top pods returns data" top_works
check "prometheus-adapter: v1beta1.custom.metrics.k8s.io is Available" apiservice_available v1beta1.custom.metrics.k8s.io
check "custom metrics API lists pods/http_requests_per_second" custom_metric_listed
check "custom metrics API has values for the metrics-app pods" custom_metric_has_values
for d in web-app metrics-app; do
  check "$d: every container has CPU and memory requests" has_requests "$d"
  check "$d: every container has CPU and memory limits" has_limits "$d"
done
check "web-app-hpa: all metrics have a value, ScalingActive=True" hpa_has_metrics web-app-hpa
check "metrics-app-hpa: all metrics have a value, ScalingActive=True" hpa_has_metrics metrics-app-hpa
check "web-app starts at minReplicas" at_min web-app web-app-hpa
check "metrics-app starts at minReplicas" at_min metrics-app metrics-app-hpa

if [ "${1:-}" = --static ] || [ "$fail" -gt 0 ]; then
  [ "$fail" -gt 0 ] && [ "${1:-}" != --static ] && info "skipping the load test: static checks failed"
  echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit
fi

# --- load, scale-up, scale-down ----------------------------------------------------------------
echo; echo "== Load: $CPU_RATE req/s to web-app, $RPS_RATE req/s to metrics-app, for $LOAD_FOR"
load/k6-run.sh "$NS" k6-cpu http://web-app/ "$CPU_RATE" "$LOAD_FOR" --background
load/k6-run.sh "$NS" k6-rps http://metrics-app/ "$RPS_RATE" "$LOAD_FOR" --background
start=$(date +%s)

peak_web=0 peak_metrics=0 up_web='' up_metrics=''
while [ $(($(date +%s) - start)) -lt "$UP_TIMEOUT" ]; do
  w=$(replicas web-app) m=$(replicas metrics-app) t=$(($(date +%s) - start))
  [ "$w" -gt "$peak_web" ] && peak_web=$w
  [ "$m" -gt "$peak_metrics" ] && peak_metrics=$m
  [ -z "$up_web" ] && [ "$w" -gt "$(min_of web-app-hpa)" ] && up_web=$t
  [ -z "$up_metrics" ] && [ "$m" -gt "$(min_of metrics-app-hpa)" ] && up_metrics=$t
  [ -n "$up_web" ] && [ -n "$up_metrics" ] && break
  sleep 5
done
if [ -n "$up_web" ]; then ok "web-app scaled above minReplicas on CPU after ${up_web}s"; else bad "web-app did not scale up within ${UP_TIMEOUT}s"; fi
if [ -n "$up_metrics" ]; then ok "metrics-app scaled above minReplicas on http_requests_per_second after ${up_metrics}s"; else bad "metrics-app did not scale up within ${UP_TIMEOUT}s"; fi

# k6 summary: "http_req_failed....: 0.00%  0 out of 359898"
failed_requests() {
  k -n "$NS" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$1" --timeout=10m >/dev/null 2>&1
  k -n "$NS" logs "$1" | awk '/http_req_failed/ { for (i = 1; i <= NF; i++) if ($i == "out") { print $(i - 1) "/" $(i + 2); exit } }'
}
for p in k6-cpu k6-rps; do
  r=$(failed_requests "$p")
  if [ -n "$r" ] && [ "${r%%/*}" = 0 ]; then ok "$p: no failed requests during scaling ($r)"; else bad "$p: failed requests during scaling (${r:-no k6 summary})"; fi
done
for d in web-app metrics-app; do
  w=$(replicas "$d"); [ "$d" = web-app ] && [ "$w" -gt "$peak_web" ] && peak_web=$w
  [ "$d" = metrics-app ] && [ "$w" -gt "$peak_metrics" ] && peak_metrics=$w
done
info "peak replicas: web-app $peak_web, metrics-app $peak_metrics"

echo; echo "== Scale-down after the load (stabilization window 300s, then at most 50% per 60s)"
end=$(date +%s) down_web='' down_metrics=''
while [ $(($(date +%s) - end)) -lt "$DOWN_TIMEOUT" ]; do
  t=$(($(date +%s) - end))
  [ -z "$down_web" ] && at_min web-app web-app-hpa && down_web=$t
  [ -z "$down_metrics" ] && at_min metrics-app metrics-app-hpa && down_metrics=$t
  [ -n "$down_web" ] && [ -n "$down_metrics" ] && break
  sleep 10
done
if [ -n "$down_web" ]; then ok "web-app back at minReplicas ${down_web}s after the load"; else bad "web-app not back at minReplicas within ${DOWN_TIMEOUT}s"; fi
if [ -n "$down_metrics" ]; then ok "metrics-app back at minReplicas ${down_metrics}s after the load"; else bad "metrics-app not back at minReplicas within ${DOWN_TIMEOUT}s"; fi
# Scaling down before the window would mean the behavior block isn't applied.
for pair in "web-app:$down_web" "metrics-app:$down_metrics"; do
  d=${pair%%:*} s=${pair#*:}
  if [ -n "$s" ] && [ "$s" -lt 240 ]; then bad "$d scaled down after ${s}s, before the 300s stabilization window"; fi
done

k -n "$NS" delete pod k6-cpu k6-rps --ignore-not-found >/dev/null
echo; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
