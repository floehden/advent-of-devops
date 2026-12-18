# Start a kind cluster with the port mapping from step 2
kind create cluster --name dev --config kind-config.yaml

# Verify
kubectl get nodes
# NAME                STATUS   ROLES           AGE   VERSION
# dev-control-plane   Ready    control-plane   1m    v1.37.0
# dev-worker          Ready    <none>          1m    v1.37.0
# dev-worker2         Ready    <none>          1m    v1.37.0

# Install the Gateway API CRDs and the controller (step 4, kind variant)
# before the app: test-app.yaml contains a Gateway and an HTTPRoute.

# Deploy application
kubectl apply -f test-app.yaml

# Wait for deployment
kubectl wait --for=condition=available --timeout=60s deployment/hello -n demo

# Check pods
kubectl get pods -n demo
# NAME                     READY   STATUS    RESTARTS   AGE
# hello-5d7f8c9b4d-abc12   1/1     Running   0          30s
# hello-5d7f8c9b4d-def34   1/1     Running   0          30s

# Port forward to access
kubectl port-forward -n demo svc/hello 8080:80

# Test
curl http://localhost:8080
# Hello, world!
# Version: 1.0.0
