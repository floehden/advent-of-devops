#!/usr/bin/env bash
# Builds the Day 22 environment on kind, k3d or both. Safe to run again.
#   1. pinned CLIs in .bin (tools.sh)
#   2. one local registry container on 127.0.0.1:5001, shared by both clusters
#   3. the cluster (kind-config.yaml or k3d-config.yaml); its nodes pull localhost:5001/* from
#      the registry container
#   4. Gateway API CRDs and NGINX Gateway Fabric, then the shared Gateway in platform/
#
# The app itself is deployed by Skaffold or Tilt, see the README.
#
#   ./setup.sh kind          # kind cluster, Gateway on 127.0.0.1:8080
#   ./setup.sh k3d           # k3d cluster, Gateway on 127.0.0.1:8081
#   ./setup.sh both          # both clusters side by side
#   ./setup.sh kind down     # delete one cluster
#   ./setup.sh down          # delete both clusters and the registry
set -euo pipefail
cd "$(dirname "$0")"

NAME=advent-day22
REGISTRY=day22-registry
REGISTRY_PORT=5001 # 5000 is taken by AirPlay on macOS
REGISTRY_IMAGE=registry:3.1.4@sha256:5899cc96578f6bebce9d7cf8a910ced5f15b42ca5914544d2552ba8e89cfb92a
NGF_VERSION=2.9.2

./tools.sh >/dev/null
# shellcheck source=env.sh
. ./env.sh

ctx() { case $1 in kind) echo "kind-$NAME" ;; k3d) echo "k3d-$NAME" ;; esac; }
exists() {
  case $1 in
    kind) grep -qx "$NAME" <<<"$(kind get clusters 2>/dev/null)" ;;
    k3d) k3d cluster get "$NAME" >/dev/null 2>&1 ;;
  esac
}
delete() {
  case $1 in
    kind) kind delete cluster --name "$NAME" ;;
    k3d) k3d cluster delete "$NAME" ;;
  esac
}

registry() {
  if [ "$(docker inspect -f '{{.State.Running}}' "$REGISTRY" 2>/dev/null)" != true ]; then
    echo "--- registry on 127.0.0.1:$REGISTRY_PORT"
    docker rm -f "$REGISTRY" >/dev/null 2>&1 || true
    docker run -d --restart=always --name "$REGISTRY" -p "127.0.0.1:$REGISTRY_PORT:5000" "$REGISTRY_IMAGE" >/dev/null
  fi
}

# The registry joins the cluster's Docker network, so nodes reach it by name.
connect_registry() { # network
  if [ "$(docker inspect -f "{{json (index .NetworkSettings.Networks \"$1\")}}" "$REGISTRY")" = null ]; then
    docker network connect "$1" "$REGISTRY"
  fi
}

create_kind() {
  if ! exists kind; then
    # kind always makes the new cluster kubectl's current context; put the previous one back.
    local prev
    prev=$(kubectl config current-context 2>/dev/null || true)
    kind create cluster --config kind-config.yaml
    [ -n "$prev" ] && kubectl config use-context "$prev" >/dev/null
  fi
  connect_registry kind
  # Inside a node, localhost is the node itself: hosts.toml tells containerd where
  # localhost:5001 really is.
  local node
  for node in $(kind get nodes --name "$NAME"); do
    docker exec "$node" mkdir -p "/etc/containerd/certs.d/localhost:$REGISTRY_PORT"
    printf '[host."http://%s:5000"]\n' "$REGISTRY" |
      docker exec -i "$node" cp /dev/stdin "/etc/containerd/certs.d/localhost:$REGISTRY_PORT/hosts.toml"
  done
}

create_k3d() {
  # k3s reads the mirror from registries.yaml, written by k3d from k3d-config.yaml.
  exists k3d || k3d cluster create --config k3d-config.yaml
  connect_registry "k3d-$NAME"
}

# On Linux, every node container's kubelet (or k3s) uses inotify instances of the host. With
# kind and k3d side by side, the usual default of 128 can run out and nodes crash on start.
inotify_check() {
  local f=/proc/sys/fs/inotify/max_user_instances
  if [ -r "$f" ] && [ "$(cat "$f")" -lt 512 ]; then
    echo "warning: fs.inotify.max_user_instances is $(cat "$f"); with both clusters, raise it:" >&2
    echo "  sudo sysctl -w fs.inotify.max_user_watches=524288 fs.inotify.max_user_instances=512" >&2
  fi
  return 0
}

up() { # kind|k3d
  local c=$1 k
  k=$(ctx "$c")
  echo "=== $c"
  registry
  "create_$c"
  kubectl --context "$k" wait --for=condition=Ready nodes --all --timeout=180s >/dev/null

  # KEP-1755: tells tools such as Tilt where to push for this cluster.
  kubectl --context "$k" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:$REGISTRY_PORT"
    help: "https://kind.sigs.k8s.io/docs/user/local-registry/"
EOF

  echo "--- Gateway API CRDs and NGINX Gateway Fabric $NGF_VERSION"
  local crds want have _
  crds=$(kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/gateway-api/standard?ref=v$NGF_VERSION")
  want=$(sed -n 's/^ *gateway.networking.k8s.io\/bundle-version: //p' <<<"$crds" | head -1)
  if [ "$c" = k3d ]; then
    # k3s ships the Gateway API CRDs itself (HelmChart gateway-api-crd, which takes ownership of
    # them). Applying ours as well races with that chart, so use k3s' CRDs if the version is the
    # one NGINX Gateway Fabric was built for.
    for _ in $(seq 1 60); do
      have=$(kubectl --context "$k" get crd gateways.gateway.networking.k8s.io \
        -o jsonpath='{.metadata.annotations.gateway\.networking\.k8s\.io/bundle-version}' 2>/dev/null || true)
      [ -n "$have" ] && break
      sleep 2
    done
    if [ "$have" != "$want" ]; then
      echo "k3s ships Gateway API ${have:-nothing}, NGINX Gateway Fabric $NGF_VERSION wants $want" >&2
      exit 1
    fi
    echo "Gateway API $have from k3s"
  else
    kubectl --context "$k" apply --server-side -f - >/dev/null <<<"$crds"
    echo "Gateway API $want from NGINX Gateway Fabric"
  fi
  helm --kube-context "$k" upgrade --install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric \
    --version "$NGF_VERSION" --namespace nginx-gateway --create-namespace \
    -f "platform/ngf-values-$c.yaml" --wait --timeout 5m >/dev/null
  kubectl --context "$k" wait --for=condition=Accepted gatewayclass/nginx --timeout=120s >/dev/null

  echo "--- shared Gateway"
  kubectl --context "$k" apply -f platform/gateway.yaml >/dev/null
  kubectl --context "$k" -n gateway wait --for=condition=Programmed gateway/dev-gateway --timeout=180s >/dev/null
  local port=8080
  [ "$c" = k3d ] && port=8081
  echo "Ready: $k. Deploy the app with 'skaffold run --kube-context $k' or 'tilt up --context $k',"
  echo "then curl -H 'Host: hello.local' http://127.0.0.1:$port/"
}

case "${1:-}:${2:-}" in
  kind: | k3d:) up "$1" ;;
  both:) inotify_check && up kind && up k3d ;;
  kind:down | k3d:down) delete "$1" ;;
  down:)
    for c in kind k3d; do exists "$c" && delete "$c"; done
    docker rm -f "$REGISTRY" >/dev/null 2>&1 || true
    ;;
  *) echo "usage: $0 kind|k3d|both [down] | down" >&2; exit 2 ;;
esac
