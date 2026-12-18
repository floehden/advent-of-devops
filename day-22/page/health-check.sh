# 1. Cluster running
kubectl cluster-info
# Should show cluster endpoint

# 2. Nodes ready
kubectl get nodes
# All should be Ready

# 3. Core services running
kubectl get pods -n kube-system
# All should be Running

# 4. Can deploy apps
kubectl run test --image=nginx --port=80
kubectl wait --for=condition=ready pod/test
# Should succeed

# 5. Networking works
kubectl exec test -- curl http://kubernetes.default.svc.cluster.local
# Should connect

# 6. DNS works
kubectl run dnstest --image=busybox --command -- sleep 3600
kubectl exec dnstest -- nslookup kubernetes.default
# Should resolve

# Cleanup
kubectl delete pod test dnstest
