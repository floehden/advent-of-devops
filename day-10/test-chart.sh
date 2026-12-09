#!/usr/bin/env bash
# Static tests for the chart: no cluster needed. Lint, schema validation, rendered output per
# environment, and values that must be rejected.
#
#   ./test-chart.sh
set -euo pipefail
cd "$(dirname "$0")"

CHART=demo-app
K8S_VERSION="${K8S_VERSION:-1.37.0}"
pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
render() { helm template demo-app "$CHART" --kube-version "$K8S_VERSION" "$@"; }
# kind/field from the rendered manifests, e.g. get Deployment .spec.replicas -f values-dev.yaml
# Two yq calls: filtering and evaluating in one expression printed blank lines for the other
# documents when the expression builds an array (`[...] | join`). Prints nothing (not "null")
# if no manifest of that kind is rendered.
get() {
  local kind=$1 expr=$2 docs
  shift 2
  docs=$(render "$@" | yq -N "select(.kind == \"$kind\")")
  if [[ -n "$docs" ]]; then yq -N "$expr" <<<"$docs"; fi
}

valid_manifests() { render -f "$CHART/$1" | kubeconform -strict -kubernetes-version "$K8S_VERSION" - >/dev/null; }

echo "Lint and schema validation, per environment"
for file in values.yaml values-dev.yaml values-staging.yaml values-prod.yaml; do
  check "$file: helm lint --strict" helm lint --strict --quiet "$CHART" --kube-version "$K8S_VERSION" -f "$CHART/$file"
  check "$file: rendered manifests valid for Kubernetes $K8S_VERSION (kubeconform -strict)" valid_manifests "$file"
done

echo "Environment differences"
check "dev: 1 replica" test "$(get Deployment .spec.replicas -f $CHART/values-dev.yaml)" = 1
check "dev: no Ingress, no PDB, no HPA" test -z "$(render -f $CHART/values-dev.yaml | yq -N 'select(.kind == "Ingress" or .kind == "PodDisruptionBudget" or .kind == "HorizontalPodAutoscaler") | .kind')"
check "staging: 2 replicas" test "$(get Deployment .spec.replicas -f $CHART/values-staging.yaml)" = 2
check "staging: Ingress for demo-staging.example.com" test "$(get Ingress '.spec.rules[0].host' -f $CHART/values-staging.yaml)" = demo-staging.example.com
check "prod: Deployment has no replicas field (the HPA owns it)" test "$(get Deployment '.spec | has("replicas")' -f $CHART/values-prod.yaml)" = false
check "prod: HPA 3-10 pods at 70 % CPU" test "$(get HorizontalPodAutoscaler '[.spec.minReplicas, .spec.maxReplicas, .spec.metrics[0].resource.target.averageUtilization] | join("-")' -f $CHART/values-prod.yaml)" = 3-10-70
check "prod: Ingress with TLS" test "$(get Ingress '.spec.tls[0].secretName' -f $CHART/values-prod.yaml)" = demo-example-com-tls
check "APP_NAME per environment" test "$(for e in dev staging prod; do get ConfigMap .data.APP_NAME -f "$CHART/values-$e.yaml"; done | sort -u | wc -l | tr -d ' ')" = 3

echo "Templating"
app_version=$(yq .appVersion "$CHART/Chart.yaml")
check "image tag defaults to appVersion ($app_version)" test "$(get Deployment '.spec.template.spec.containers[0].image')" = "demo-app:$app_version"
check "VERSION in the ConfigMap follows image.tag" test "$(get ConfigMap .data.VERSION --set image.tag=1.2.3)" = 1.2.3
sum() { get Deployment '.spec.template.metadata.annotations."checksum/config"' "$@"; }
check "checksum/config changes when the config changes" test "$(sum)" != "$(sum --set config.appName=Other)"
check "checksum/config stays the same when only replicas change" test "$(sum)" = "$(sum --set replicaCount=5)"
check "release name containing the chart name isn't repeated (demo-app-dev, not demo-app-dev-demo-app)" \
  test "$(helm template demo-app-dev "$CHART" | yq -N 'select(.kind == "Deployment") | .metadata.name')" = demo-app-dev
check "PDB not rendered for a single replica, even when enabled" \
  test -z "$(get PodDisruptionBudget .kind --set replicaCount=1 --set podDisruptionBudget.enabled=true)"

echo "Values that must be rejected"
rejects() {
  local what=$1; shift
  local out
  if out=$(render "$@" 2>&1); then fail "$what: accepted"; fi
  # The schema error is on a line like "- at '/replicaCount': got string, want integer".
  pass "$what: $( (grep -m1 -E "^- at |execution error" <<<"$out" || head -1 <<<"$out") | sed 's/^- //; s/^Error: //' | cut -c1-110)"
}
rejects "replicaCount=0" --set replicaCount=0
rejects "replicaCount as a string" --set-string replicaCount=three
rejects "image.tag=latest" --set image.tag=latest
rejects "unknown service type" --set service.type=Foo
rejects "typo in a key (replicacount)" --set replicacount=3
rejects "ingress enabled without hosts" --set ingress.enabled=true
rejects "autoscaling min > max" --set autoscaling.enabled=true --set autoscaling.minReplicas=5 --set autoscaling.maxReplicas=2
rejects "privileged port" --set containerPort=80

printf '\nAll chart tests passed.\n'
