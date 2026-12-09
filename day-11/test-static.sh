#!/usr/bin/env bash
# Static tests, no cluster needed: manifests against the Kubernetes and CRD schemas, alert rules
# (syntax and unit tests), Alertmanager routing, the Alloy config, the dashboard JSON.
# promtool, amtool and alloy run from their container images unless they're on the PATH.
#
#   ./test-static.sh
set -euo pipefail
cd "$(dirname "$0")"

K8S_VERSION=1.37.0
PROMETHEUS_IMAGE=prom/prometheus:v3.16.0
ALERTMANAGER_IMAGE=prom/alertmanager:v0.35.1
ALLOY_IMAGE=grafana/alloy:v1.22.0
# JSON schemas of ServiceMonitor, PrometheusRule, ... (pinned commit of datreeio/CRDs-catalog)
CRD_SCHEMAS="https://raw.githubusercontent.com/datreeio/CRDs-catalog/e77573f8bd91a04b640a8547b5815a326a1de875/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json"
# Same versions as deploy.sh
KPS_VERSION=$(sed -n 's/^KPS_VERSION=\([^ ]*\).*/\1/p' deploy.sh)
LOKI_VERSION=$(sed -n 's/^LOKI_VERSION=\([^ ]*\).*/\1/p' deploy.sh)
ALLOY_VERSION=$(sed -n 's/^ALLOY_VERSION=\([^ ]*\).*/\1/p' deploy.sh)

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
# quiet <command...>: no output, unless the command fails
quiet() { local out; out=$("$@" 2>&1) || { echo "$out" >&2; return 1; }; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# tool <name> <image> <args...>: runs the binary if installed, else the image (with $WORK as /w)
tool() {
  local name=$1 image=$2; shift 2
  # type -P: a binary on the PATH, not the wrapper function of the same name below
  if type -P "$name" >/dev/null; then (cd "$WORK" && "$name" "$@"); else
    # As the calling user: the images run as "nobody", who can't read the 0700 directory from
    # mktemp on Linux (Docker Desktop on macOS doesn't enforce the owner, so it works there).
    docker run --rm --user "$(id -u):$(id -g)" -v "$WORK:/w" -w /w --entrypoint "$name" "$image" "$@"
  fi
}
promtool() { tool promtool "$PROMETHEUS_IMAGE" "$@"; }
amtool() { tool amtool "$ALERTMANAGER_IMAGE" "$@"; }
alloy() { tool alloy "$ALLOY_IMAGE" "$@"; }
# Fails if a resource is invalid, has no schema, or if there are no resources at all: kubeconform
# reports success for 0 resources (e.g. given a path it can't read, like <(command)).
kubeconform_() {
  local out
  out=$(kubeconform -strict -summary -kubernetes-version "$K8S_VERSION" -schema-location default -schema-location "$CRD_SCHEMAS" "$@") || { echo "$out" >&2; return 1; }
  grep -Eq 'Summary: [1-9][0-9]* resources? found.*Invalid: 0, Errors: 0, Skipped: 0' <<<"$out" || { echo "$out" >&2; return 1; }
}

echo "Manifests"
kubectl kustomize k8s >"$WORK/app.yaml"
check "k8s/ (kustomize) valid for Kubernetes $K8S_VERSION, incl. ServiceMonitor and PrometheusRule ($(yq -N '.kind' "$WORK/app.yaml" | wc -l | tr -d ' ') resources)" \
  kubeconform_ "$WORK/app.yaml"
check "monitoring/alert-receiver.yaml valid" kubeconform_ monitoring/alert-receiver.yaml
charts_valid() {
  helm template monitoring kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts \
    --version "$KPS_VERSION" -n monitoring -f monitoring/kube-prometheus-stack.yaml --kube-version "$K8S_VERSION" >"$WORK/kps.yaml" &&
    helm template loki oci://ghcr.io/grafana-community/helm-charts/loki --version "$LOKI_VERSION" \
      -n monitoring -f monitoring/loki.yaml --kube-version "$K8S_VERSION" >"$WORK/loki.yaml" 2>/dev/null &&
    helm template alloy alloy --repo https://grafana.github.io/helm-charts --version "$ALLOY_VERSION" \
      -n monitoring -f monitoring/alloy.yaml --kube-version "$K8S_VERSION" >"$WORK/alloy.yaml" &&
    kubeconform_ "$WORK/kps.yaml" "$WORK/loki.yaml" "$WORK/alloy.yaml"
}
check "the three charts render with our values, output valid (kube-prometheus-stack $KPS_VERSION, Loki $LOKI_VERSION, Alloy $ALLOY_VERSION)" \
  charts_valid

echo "Alert rules"
yq .spec k8s/prometheusrule.yaml >"$WORK/rules.yaml"
cp tests/alerts-test.yaml "$WORK/"
check "promtool check rules" quiet promtool check rules rules.yaml
check "promtool test rules: $(grep -c '^  - interval:' tests/alerts-test.yaml) scenarios (fires, stays quiet, absent targets, probes excluded)" \
  quiet promtool test rules alerts-test.yaml
alerts_documented() {
  local alert missing=""
  for alert in $(yq '.spec.groups[].rules[].alert' k8s/prometheusrule.yaml); do
    [[ $(yq ".spec.groups[].rules[] | select(.alert == \"$alert\") | [.labels.severity, .labels.namespace, .annotations.summary, .annotations.runbook_url] | map(select(. != null)) | length" k8s/prometheusrule.yaml) == 4 ]] &&
      grep -qx "#### $alert" README.md || missing+=" $alert"
  done
  [[ -z $missing ]] || { echo "missing labels/annotations or runbook:$missing" >&2; return 1; }
}
check "every alert has severity, namespace, summary, runbook_url, and a runbook section in README.md" alerts_documented

echo "Alertmanager"
yq '.alertmanager.config' monitoring/kube-prometheus-stack.yaml >"$WORK/alertmanager.yaml"
check "amtool check-config" quiet amtool check-config alertmanager.yaml
route() { amtool config routes test --config.file=alertmanager.yaml "$@"; }
check "demo-app alerts go to demo-app-team" test "$(route namespace=demo-app alertname=DemoAppDown severity=critical)" = demo-app-team
check "Watchdog goes nowhere (null), other alerts too" test "$(route alertname=Watchdog)/$(route namespace=kube-system alertname=KubePodCrashLooping)" = "null/null"

echo "Alloy"
yq '.alloy.configMap.content' monitoring/alloy.yaml >"$WORK/config.alloy"
check "alloy validate (syntax, component names, arguments)" quiet alloy validate config.alloy

echo "Dashboard"
DASH=k8s/dashboards/demo-app.json
check "valid JSON, uid demo-app" test "$(jq -r .uid "$DASH")" = demo-app
check "panel ids unique" test "$(jq '[.panels[].id] | length == (unique | length)' "$DASH")" = true
check "every query uses the provisioned data sources (prometheus, loki)" \
  test "$(jq '[.panels[] | select(.targets) | .datasource.uid] | unique' -c "$DASH")" = '["loki","prometheus"]'
# Every PromQL query of the dashboard as a recording rule: one promtool call checks them all.
# ($__rate_interval is Grafana's: replaced by a fixed range.)
jq '{groups: [{name: "dashboard", rules: [.panels[] | select(.datasource.uid == "prometheus") | .targets[]
  | {record: "dashboard_query", expr: (.expr | gsub("\\$__rate_interval"; "1m"))}]}]}' "$DASH" >"$WORK/dashboard-rules.json"
check "every PromQL query of the dashboard parses ($(jq '.groups[0].rules | length' "$WORK/dashboard-rules.json") queries)" \
  quiet promtool check rules dashboard-rules.json

printf '\nAll static tests passed.\n'
