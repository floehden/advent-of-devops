# Kind: localhost:80 is mapped to the proxy's NodePort
curl -H "Host: hello.local" http://localhost/

# Or add a hosts entry and use the name
echo "127.0.0.1 hello.local" | sudo tee -a /etc/hosts
curl http://hello.local

# k3d: the load balancer listens on localhost:8080
curl -H "Host: hello.local" http://localhost:8080/

# Minikube: run the tunnel in a separate terminal, then use the external IP
minikube tunnel
EXTERNAL_IP=$(kubectl get svc hello-gateway-nginx -n demo \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
curl -H "Host: hello.local" "http://$EXTERNAL_IP/"

# Any cluster: port-forward the proxy (keep it running in a separate terminal)
kubectl port-forward -n demo svc/hello-gateway-nginx 8081:80
curl -H "Host: hello.local" http://localhost:8081/

# A request for another host name gets a 404 from the proxy,
# because no HTTPRoute matches it
curl -i -H "Host: other.local" http://localhost:8081/
