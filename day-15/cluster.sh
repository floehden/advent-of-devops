#!/usr/bin/env bash
# Local environment for Day 15: a registry container and a kind cluster that pulls from it.
#
#   ./cluster.sh up      # registry on localhost:5001, cluster advent-day15
#   ./cluster.sh down    # deletes both
#
# Follows https://kind.sigs.k8s.io/docs/user/local-registry/
set -euo pipefail

CLUSTER=advent-day15
REG_NAME=kind-registry
REG_PORT=5001
REG_IMAGE="registry:3@sha256:478f5cb50b0be69cec368703677c25cfc92f69b47dc35ad0d79f797f461f00d2"
cd "$(dirname "$0")"

up() {
  if [ "$(docker inspect -f '{{.State.Running}}' "$REG_NAME" 2>/dev/null || true)" != true ]; then
    docker rm -f "$REG_NAME" >/dev/null 2>&1 || true
    docker run -d --restart=always -p "127.0.0.1:${REG_PORT}:5000" --network bridge \
      --name "$REG_NAME" "$REG_IMAGE" >/dev/null
    echo "registry: localhost:${REG_PORT}"
  fi

  if ! grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)"; then
    kind create cluster --config kind-config.yaml
  fi

  # Inside the nodes, localhost:5001 is the node itself: point it at the registry container.
  local dir="/etc/containerd/certs.d/localhost:${REG_PORT}" node
  for node in $(kind get nodes --name "$CLUSTER"); do
    docker exec "$node" mkdir -p "$dir"
    printf '[host."http://%s:5000"]\n' "$REG_NAME" | docker exec -i "$node" cp /dev/stdin "$dir/hosts.toml"
  done
  if [ "$(docker inspect -f '{{json .NetworkSettings.Networks.kind}}' "$REG_NAME")" = null ]; then
    docker network connect kind "$REG_NAME"
  fi

  # Documents the registry for tools that look for it (KEP-1755).
  kubectl --context "kind-$CLUSTER" apply -f - >/dev/null <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:${REG_PORT}"
YAML
  kubectl --context "kind-$CLUSTER" wait --for=condition=Ready nodes --all --timeout=120s >/dev/null
  echo "cluster: kind-$CLUSTER"
}

down() {
  kind delete cluster --name "$CLUSTER" || true
  docker rm -f "$REG_NAME" >/dev/null 2>&1 || true
}

case "${1:-}" in
  up) up ;;
  down) down ;;
  *) echo "usage: $0 up|down" >&2; exit 2 ;;
esac
