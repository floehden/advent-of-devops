#!/bin/bash

set -euo pipefail

CLUSTER_NAME="${1:-dev}"
TOOL="${2:-kind}"

NGF_VERSION="2.8.0"

echo "Starting local Kubernetes cluster..."
echo "Tool: $TOOL"
echo "Name: $CLUSTER_NAME"

case $TOOL in
  minikube)
    minikube start \
      --profile=$CLUSTER_NAME \
      --cpus=4 \
      --memory=8192 \
      --kubernetes-version=v1.37.0

    minikube addons enable metrics-server -p $CLUSTER_NAME
    GATEWAY_SERVICE_ARGS=()
    ;;

  kind)
    kind create cluster \
      --name=$CLUSTER_NAME \
      --config=kind-config.yaml

    # NodePort 30080 is mapped to localhost:80 in kind-config.yaml
    GATEWAY_SERVICE_ARGS=(
      --set nginx.service.type=NodePort
      --set-json 'nginx.service.nodePorts=[{"port":30080,"listenerPort":80}]'
    )
    ;;

  k3d)
    k3d cluster create $CLUSTER_NAME \
      --agents 2 \
      --port "8080:80@loadbalancer" \
      --k3s-arg "--disable=traefik@server:*"
    GATEWAY_SERVICE_ARGS=()
    ;;

  *)
    echo "Unknown tool: $TOOL"
    echo "Usage: $0 <cluster-name> <minikube|kind|k3d>"
    exit 1
    ;;
esac

echo "Installing the Gateway API CRDs and NGINX Gateway Fabric $NGF_VERSION..."
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/gateway-api/standard?ref=v$NGF_VERSION" \
  | kubectl apply -f -
helm install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric \
  --version "$NGF_VERSION" \
  --namespace nginx-gateway \
  --create-namespace \
  --set nginx.service.externalTrafficPolicy=Cluster \
  ${GATEWAY_SERVICE_ARGS[@]+"${GATEWAY_SERVICE_ARGS[@]}"}  # empty-array safe on macOS bash 3.2
kubectl wait --timeout=5m -n nginx-gateway \
  deployment/ngf-nginx-gateway-fabric --for=condition=Available

echo "✅ Cluster created successfully"
kubectl cluster-info
kubectl get nodes
