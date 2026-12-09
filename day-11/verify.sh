#!/usr/bin/env bash
# Verifies the observability setup end to end (run ./deploy.sh first): the page's checklist
# (targets, metrics, Grafana, dashboards, logs, alerts), plus traffic that makes the alerts fire
# and reach Alertmanager's receiver. Takes about 5 minutes, mostly waiting for alerts.
#
#   ./verify.sh
#   KUBE_CONTEXT=my-cluster ./verify.sh
set -euo pipefail
cd "$(dirname "$0")"

KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day11}"

k() { kubectl --context "$KUBE_CONTEXT" "$@"; }
pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
step() { printf '\n== %s\n' "$*"; }
# wait_for <seconds> <command...>: retry until the command succeeds
wait_for() {
  local deadline=$((SECONDS + $1)); shift
  until "$@"; do ((SECONDS < deadline)) || return 1; sleep 5; done
}

# No port-forwards for the APIs: the API server proxies to a Service (needs only kubectl access).
svc() { echo "/api/v1/namespaces/$1/services/$2/proxy"; }
PROM=$(svc monitoring monitoring-kube-prometheus-prometheus:9090)
ALERTMANAGER=$(svc monitoring monitoring-kube-prometheus-alertmanager:9093)
LOKI=$(svc monitoring loki:3100)
APP=$(svc demo-app demo-app:http)
uri() { jq -rn --arg v "$1" '$v | @uri'; }
# Instant PromQL query; prints the first value (empty if there's no result).
prom() { k get --raw "$PROM/api/v1/query?query=$(uri "$1")" | jq -r '.data.result[0].value[1] // empty'; }
# LogQL metric query over the last 15 minutes; prints the first value.
loki() { k get --raw "$LOKI/loki/api/v1/query?query=$(uri "$1")" | jq -r '.data.result[0].value[1] // empty'; }
# GET a path of the app through its Service (5xx answers make kubectl exit non-zero: ignored).
app_get() { k get --raw "$APP$1" >/dev/null 2>&1 || true; }
# at_least <value> <minimum>: false for empty values and NaN (awk would compare "NaN" as text)
at_least() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a ~ /^[0-9.]+([eE][-+]?[0-9]+)?$/ && a + 0 >= b) }'; }

firing() { [[ $(prom "ALERTS{alertname=\"$1\", alertstate=\"firing\"}") == 1 ]]; }
in_alertmanager() { k get --raw "$ALERTMANAGER/api/v2/alerts?filter=$(uri "alertname=\"$1\"")" | jq -e 'any(.[]; .receivers[].name == "demo-app-team")' >/dev/null; }
# The receiver prints one JSON line per alert and notification (see monitoring/alert-receiver.yaml).
# received <alert> <firing|resolved>: the receiver's latest notification for the alert has that
# status. Not "a new line since the start": Alertmanager deduplicates by label set, so an alert
# that fires again before its resolution was sent (a rerun within minutes) isn't sent again.
received() {
  k -n monitoring logs deploy/alert-receiver \
    | jq -Rse --arg a "$1" --arg s "$2" '[split("\n")[] | fromjson? | select(.alertname == $a)] | last.status == $s' >/dev/null
}

# Grafana's API needs a login: port-forward to a free local port, admin password from the Secret.
GRAFANA_LOG=$(mktemp)
k -n monitoring port-forward svc/monitoring-grafana 0:80 >"$GRAFANA_LOG" 2>&1 &
PF_PID=$!
LOAD_PID=
cleanup() {
  kill "$PF_PID" ${LOAD_PID:+"$LOAD_PID"} 2>/dev/null || true
  wait 2>/dev/null || true # no "Terminated" job messages
  rm -f "$GRAFANA_LOG"
}
trap cleanup EXIT
wait_for 30 grep -q 'Forwarding from 127.0.0.1' "$GRAFANA_LOG" || fail "port-forward to Grafana: $(cat "$GRAFANA_LOG")"
GRAFANA="http://127.0.0.1:$(sed -n 's/.*127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$GRAFANA_LOG" | head -1)"
GRAFANA_PASSWORD=$(k -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d)
grafana() { curl -fsS -u "admin:$GRAFANA_PASSWORD" -H 'Content-Type: application/json' "$GRAFANA$1" "${@:2}"; }

step "Stack"
all_ready() { k -n monitoring wait --for=condition=Ready pods --all --timeout=180s >/dev/null; }
check "all pods in monitoring are ready" all_ready
check "Alloy collects logs on every node (DaemonSet: $(k -n monitoring get ds alloy -o jsonpath='{.status.numberReady}/{.status.desiredNumberScheduled}') ready)" \
  test "$(k -n monitoring get ds alloy -o jsonpath='{.status.numberReady}')" = "$(k -n monitoring get ds alloy -o jsonpath='{.status.desiredNumberScheduled}')"

pvc_bound() { test "$(k -n monitoring get pvc -l app.kubernetes.io/name=prometheus -o jsonpath='{.items[*].status.phase}')" = Bound; }
check "Prometheus keeps its data on a PersistentVolume (survives pod restarts)" pvc_bound

step "1. Prometheus scrapes the app"
targets_up() { test "$(prom 'count(up{job="demo-app"} == 1)')" = "$(k -n demo-app get deploy demo-app -o jsonpath='{.spec.replicas}')"; }
# A new ServiceMonitor takes up to ~2 min: operator -> config Secret -> config reloader -> Prometheus.
check "every demo-app pod is a target and UP" wait_for 180 targets_up
down=$(k get --raw "$PROM/api/v1/targets?state=active" | jq -r '[.data.activeTargets[] | select(.health != "up") | .labels.job] | unique | join(", ")')
check "no scrape target of the stack is down${down:+ (down: $down)}" test -z "$down"

step "2. Custom metrics"
# The page's load loop, shortened: /, /api/data, /api/slow, plus paths no route matches.
for _ in $(seq 20); do app_get /; app_get /api/data; done
slow=()
for _ in 1 2 3; do app_get /api/slow & slow+=($!); done
for path in /wp-login.php /api/data/123 "/random-$RANDOM"; do app_get "$path"; done
wait "${slow[@]}" # not a bare `wait`: that would also wait for the port-forward
data_counted() { at_least "$(prom 'sum(http_requests_total{job="demo-app", route="/api/data"})')" 20; }
check "http_requests_total counts the 20 requests to /api/data" wait_for 60 data_counted
check "histogram, in-flight gauge and default metrics (memory, event loop) exist" \
  test "$(prom 'count(count by (__name__) ({job="demo-app", __name__=~"http_request_duration_seconds_bucket|http_requests_in_flight|process_resident_memory_bytes|nodejs_eventloop_lag_p99_seconds"}))')" = 4
# From the cumulative buckets, not rate(): a series is born at its first scrape with the value it
# already has (here 1-3), so rate() sees no increase and the quantile of 0/0 is NaN.
slow_p95=$(prom 'histogram_quantile(0.95, sum by (le) (http_request_duration_seconds_bucket{job="demo-app", route="/api/slow"}))')
check "p95 latency of /api/slow is about 2 s (between buckets 1 and 2.5: $slow_p95 s)" at_least "$slow_p95" 1.5
routes=$(k get --raw "$PROM/api/v1/label/route/values?match[]=$(uri '{job="demo-app"}')" | jq -r '.data | join(" ")')
unmatched_only() {
  [[ -z $(prom 'count(http_requests_total{job="demo-app", route=~"/wp-login.php|/api/data/123|/random-.*"})') ]] &&
    [[ -n $(prom 'http_requests_total{job="demo-app", route="unmatched"}') ]]
}
check "unknown paths are counted as route=\"unmatched\", not one series each (routes: $routes)" unmatched_only

step "3. and 4. Grafana: data sources and the dashboard"
for ds in prometheus loki; do
  check "data source $ds: $(grafana "/api/datasources/uid/$ds/health" | jq -r .message)" \
    test "$(grafana "/api/datasources/uid/$ds/health" | jq -r .status)" = OK
done
# Grafana's own query API, the same request Explore and the panels send.
ds_query() { # <datasource uid> <expr>: prints the number of data points returned
  grafana /api/ds/query -d "$(jq -cn --arg ds "$1" --arg q "$2" '{from: "now-15m", to: "now", queries: [{refId: "A", datasource: {uid: $ds}, expr: $q, range: true, queryType: "range", maxDataPoints: 100}]}')" \
    | jq '[.results[] | select(.error == null) | .frames[].data.values[1] // [] | length] | add // -1'
}
check "Grafana queries Prometheus: http_requests_total ($(ds_query prometheus http_requests_total) points)" \
  at_least "$(ds_query prometheus http_requests_total)" 1
dashboard=$(grafana /api/dashboards/uid/demo-app)
check "dashboard \"$(jq -r .dashboard.title <<<"$dashboard")\" loaded from the app's ConfigMap ($(jq '[.dashboard.panels[] | select(.type != "row")] | length' <<<"$dashboard") panels)" \
  test "$(jq -r '.meta.provisioned' <<<"$dashboard")" = true
# Every query of every panel, through Grafana: catches typos in PromQL/LogQL and wrong data source uids.
panel_query_ok() {
  local result
  result=$(grafana /api/ds/query -d "$(jq -c '{from: "now-15m", to: "now", queries: [{refId: "A", datasource: {uid: .ds}, expr: .expr, range: true, queryType: "range", maxDataPoints: 50}]}' <<<"$1")" 2>&1) &&
    jq -e '[.results[].error] | all(. == null)' <<<"$result" >/dev/null
}
broken=$(jq -c '.dashboard.panels[] | select(.targets) | {title, ds: .datasource.uid, expr: .targets[].expr}' <<<"$dashboard" | while read -r p; do
  if ! panel_query_ok "$p"; then jq -r .title <<<"$p"; fi
done)
check "every panel query runs without error${broken:+ (broken: $broken)}" test -z "$broken"

step "5. Logs in Loki"
# Alloy tails the files within seconds; Loki makes them queryable right away.
data_logged() { at_least "$(loki 'sum(count_over_time({namespace="demo-app", container="demo-app"} | json | msg="Data endpoint accessed" [15m]))')" 20; }
check "the app's JSON logs are searchable: 20 \"Data endpoint accessed\" lines" wait_for 60 data_logged
check "warnings of the slow endpoint (| json | level=\"warn\"): $(loki 'sum(count_over_time({namespace="demo-app"} | json | level="warn" [15m]))') lines" \
  at_least "$(loki 'sum(count_over_time({namespace="demo-app"} | json | level="warn" [15m]))')" 3
check "the request log has the route, not the raw path: no \"/wp-login.php\" anywhere" \
  test -z "$(loki 'sum(count_over_time({namespace="demo-app"} |= "wp-login" [15m]))')"
namespaces=$(k get --raw "$LOKI/loki/api/v1/label/namespace/values" | jq -r '.data | join(" ")')
check "centralized: logs of every namespace, not only the app's ($namespaces)" \
  test "$(wc -w <<<"$namespaces" | tr -d ' ')" -ge 4

step "6. Alerts"
check "3 alert rules loaded from the PrometheusRule" \
  test "$(k get --raw "$PROM/api/v1/rules?type=alert" | jq '[.data.groups[] | select(.name == "demo-app") | .rules[]] | length')" = 3
# Traffic with 1 error in 4 requests and a slow request every round: p95 ~2 s, error ratio ~25 %.
(while :; do app_get /; app_get /api/data; app_get /api/error; app_get /api/slow & sleep 1; done) &
LOAD_PID=$!
for alert in DemoAppHighErrorRate DemoAppHighLatency; do
  check "$alert fires under load" wait_for 240 firing "$alert"
  check "$alert reached Alertmanager, routed to the receiver demo-app-team" wait_for 60 in_alertmanager "$alert"
  check "$alert: the receiver was notified (latest notification: firing)" wait_for 90 received "$alert" firing
done
kill "$LOAD_PID"; wait "$LOAD_PID" 2>/dev/null || true; LOAD_PID=

k -n demo-app scale deployment demo-app --replicas=0 >/dev/null
check "DemoAppDown fires when no pod is left (absent(), not up == 0)" wait_for 180 firing DemoAppDown
check "DemoAppDown: the receiver was notified (latest notification: firing)" wait_for 90 received DemoAppDown firing
k -n demo-app scale deployment demo-app --replicas=2 >/dev/null
k -n demo-app rollout status deployment/demo-app --timeout=120s >/dev/null
check "app scaled back: both targets UP again" wait_for 120 targets_up
check "DemoAppDown resolved, and the receiver was told (send_resolved)" wait_for 180 received DemoAppDown resolved

printf '\nAll checks passed (%d s).\n' "$SECONDS"
