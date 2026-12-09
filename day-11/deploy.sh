#!/usr/bin/env bash
# Installs the monitoring stack and the demo app. Idempotent: run it again after any change.
#
#   kind create cluster --config kind-config.yaml
#   ./deploy.sh
#   KUBE_CONTEXT=my-cluster ./deploy.sh   # any cluster; the image must then be pullable there
set -euo pipefail
cd "$(dirname "$0")"

KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day11}"
IMAGE=observable-app:1.0.0

# Chart versions (pinned; check for updates with `helm search repo <chart> --versions`)
KPS_VERSION=94.6.0  # prometheus-community/kube-prometheus-stack: Prometheus 3, Operator, Grafana 13
LOKI_VERSION=21.6.6 # grafana-community/loki: Loki 3.7
ALLOY_VERSION=1.16.0 # grafana/alloy: Alloy 1.22

k() { kubectl --context "$KUBE_CONTEXT" "$@"; }
h() { helm --kube-context "$KUBE_CONTEXT" "$@"; }
step() { printf '\n== %s\n' "$*"; }
# helm upgrade --install, waiting for the pods; prints one line instead of the chart's NOTES
install() {
  local release=$1; shift
  h upgrade --install "$release" "$@" -n monitoring --wait >/dev/null
  echo "release $release: $(h -n monitoring status "$release" -o json | jq -r '"\(.info.status), revision \(.version)"')"
}

step "Image"
docker build -q -t "$IMAGE" app >/dev/null
if [[ $KUBE_CONTEXT == kind-* ]]; then
  kind load docker-image "$IMAGE" --name "${KUBE_CONTEXT#kind-}" >/dev/null
fi
echo "$IMAGE"

step "Namespace monitoring"
# node-exporter needs the host's network, PIDs and /proc, /sys; Alloy reads /var/log/pods from the
# host. Pod Security "privileged" is the only level that allows that, so it's set explicitly.
k create namespace monitoring --dry-run=client -o yaml \
  | k label --local -f - -o yaml pod-security.kubernetes.io/enforce=privileged \
  | k apply --server-side -f -

step "kube-prometheus-stack $KPS_VERSION (Prometheus, Alertmanager, Grafana, exporters)"
install monitoring kube-prometheus-stack \
  --repo https://prometheus-community.github.io/helm-charts --version "$KPS_VERSION" \
  -f monitoring/kube-prometheus-stack.yaml --timeout 10m
k apply -f monitoring/alert-receiver.yaml

step "Loki $LOKI_VERSION"
install loki oci://ghcr.io/grafana-community/helm-charts/loki --version "$LOKI_VERSION" \
  -f monitoring/loki.yaml --timeout 5m

step "Alloy $ALLOY_VERSION"
install alloy alloy \
  --repo https://grafana.github.io/helm-charts --version "$ALLOY_VERSION" \
  -f monitoring/alloy.yaml --timeout 5m

step "Demo app (Deployment, Service, ServiceMonitor, PrometheusRule, dashboard)"
k apply -k k8s
k -n demo-app rollout status deployment/demo-app --timeout=120s
k -n monitoring rollout status deployment/alert-receiver --timeout=120s

cat <<EOF

Done. Grafana (user admin):
  kubectl --context $KUBE_CONTEXT -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo
  kubectl --context $KUBE_CONTEXT -n monitoring port-forward svc/monitoring-grafana 3000:80
  open http://localhost:3000/d/demo-app
Prometheus:
  kubectl --context $KUBE_CONTEXT -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090
EOF
