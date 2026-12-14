#!/usr/bin/env bash
# Builds the Day 16 environment: kind cluster, metrics-server, Prometheus, prometheus-adapter, the
# metrics app image, and the manifests in k8s/. Safe to run again.
#
#   ./setup.sh          # everything
#   ./setup.sh down     # delete the cluster
set -euo pipefail
cd "$(dirname "$0")"

CLUSTER=advent-day16
CTX=kind-$CLUSTER
APP_IMAGE=metrics-app:1.0.1
k() { kubectl --context "$CTX" "$@"; }
h() { helm --kube-context "$CTX" "$@"; }

if [ "${1:-}" = down ]; then
  kind delete cluster --name "$CLUSTER"
  exit 0
fi

grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)" || kind create cluster --config kind-config.yaml
k wait --for=condition=Ready nodes --all --timeout=120s

echo "--- metrics-server"
k apply -k metrics-server/
k -n kube-system rollout status deployment/metrics-server --timeout=180s

echo "--- Prometheus and prometheus-adapter"
h repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
h upgrade --install prometheus prometheus-community/prometheus --version 31.2.0 \
  -n monitoring --create-namespace -f monitoring/prometheus-values.yaml --wait --timeout 5m
h upgrade --install prometheus-adapter prometheus-community/prometheus-adapter --version 5.4.4 \
  -n monitoring -f monitoring/prometheus-adapter-values.yaml --wait --timeout 5m

echo "--- metrics app"
docker build -q -t "$APP_IMAGE" app/
kind load docker-image "$APP_IMAGE" --name "$CLUSTER"

echo "--- apps and HPAs"
k apply -f k8s/app.yaml
k apply -f k8s/hpa-cpu.yaml -f k8s/metrics-app.yaml
k -n autoscale-demo rollout status deployment/web-app --timeout=120s
k -n autoscale-demo rollout status deployment/metrics-app --timeout=120s

echo "--- waiting until both HPAs have metrics"
for _ in $(seq 1 60); do
  t=$(k -n autoscale-demo get hpa -o jsonpath='{range .items[*]}{.status.currentMetrics[*].type}{";"}{end}')
  case "$t" in *"Pods Resource;Resource;"* | *"Resource;Pods Resource;"*) break ;; esac
  sleep 5
done
k -n autoscale-demo get hpa
