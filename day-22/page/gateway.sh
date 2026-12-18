# 1. Install the Gateway API CRDs (standard channel, the version this release supports)
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/gateway-api/standard?ref=v2.8.0" \
  | kubectl apply -f -

# 2a. kind: expose the proxy on NodePort 30080, the port mapped to localhost:80.
# externalTrafficPolicy=Cluster lets the control-plane node forward to the
# proxy pod even when it runs on a worker.
helm install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric \
  --version 2.8.0 \
  --namespace nginx-gateway \
  --create-namespace \
  --set nginx.service.type=NodePort \
  --set nginx.service.externalTrafficPolicy=Cluster \
  --set-json 'nginx.service.nodePorts=[{"port":30080,"listenerPort":80}]'

# 2b. Minikube or k3d: keep the default LoadBalancer Service.
# Minikube gives it an IP through `minikube tunnel`; k3d through its built-in
# load balancer, which can send traffic to any node.
helm install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric \
  --version 2.8.0 \
  --namespace nginx-gateway \
  --create-namespace \
  --set nginx.service.externalTrafficPolicy=Cluster

# 3. Wait for the controller, then check the GatewayClass it created
kubectl wait --timeout=5m -n nginx-gateway \
  deployment/ngf-nginx-gateway-fabric --for=condition=Available
kubectl get gatewayclass nginx
# ACCEPTED should be True

kubectl get gateway,httproute -n demo
# The Gateway should show PROGRAMMED True

kubectl get svc hello-gateway-nginx -n demo
